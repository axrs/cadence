/// The relay that delivers the entries of the outbox.
library;

import 'dart:async';

import 'package:cadence_contract/cadence_contract.dart';

import '../app/app.dart';
import '../app/startup_issues.dart';
import '../support/clock.dart';
import '../support/retry_policy.dart';
import '../telemetry/logger.dart';
import '../telemetry/spans.dart';
import '../trace/span_context.dart';
import '../work/unit_of_work.dart';
import 'effect_registry.dart';
import 'outbox_store.dart';

part 'relay_support.dart';
part 'relay_delivery.dart';

/// Delivers the entries of the outbox, with the same root, work and effect registry as the app.
///
/// The relay claims a batch of entries in one work. Then it delivers each entry in its own work. The handler of the
/// effect and the `delivered` record commit together, and a failure rolls back only its own entry.
///
/// If a delivery fails, the relay does one of these steps:
///
/// - If each issue is retryable and attempts remain, the entry is due again after the backoff of the [retry].
/// - Else the entry is dead. The relay does not try it again.
///
/// The retryable issues are `UpstreamFailed`, `UpstreamTimedOut`, `UpstreamUnavailable`, `DeadlineExceeded`,
/// `Unavailable`, `Conflict` with the reason `concurrent_update`, and an exception of the handler. Data that does
/// not parse, and a type with no outbox route, are dead at once.
///
/// ```dart
/// final relay = OutboxRelay<ShopRoot, ShopDeps>(
///   root: root,
///   work: shopWork,
///   outbox: (deps) => deps.outbox,
///   effects: shopEffects,
/// );
/// final report = await relay.runOnce();
/// ```
final class OutboxRelay<R, D> {
  /// Makes the relay.
  ///
  /// - [batch]: the maximum number of entries in one claim.
  /// - [lease]: how long a claim holds an entry. If the relay stops, another relay claims the entry after the lease.
  /// - [eagerGrace]: how long the relay waits before it claims an eager entry. The app delivers it in this time.
  /// - [retry]: the attempts and the backoff for a route that has no `retry` of its own.
  OutboxRelay({
    required this.root,
    required this.work,
    required this.outbox,
    required this.effects,
    this.batch = 50,
    this.lease = const Duration(minutes: 2),
    this.eagerGrace = const Duration(seconds: 30),
    this.retry = defaultRetry,
    this.clock = const Clock.system(),
    Logger? logger,
    this.spans = const SpanExport.none(),
  }) : logger = logger ?? Logger.none();

  /// Makes a relay with the root, the work, the outbox and the effects of [app].
  ///
  /// If the app has no outbox, gives `Fail` with `Required` at `/settings/effects.outbox`. If the app has no unit of work,
  /// gives `Fail` with `Required` at `/settings/work`.
  static Checked<OutboxRelay<R, D>> of<R, D>(
    App<R, D> app, {
    int batch = 50,
    Duration lease = const Duration(minutes: 2),
    Duration eagerGrace = const Duration(seconds: 30),
    RetryPolicy retry = defaultRetry,
    Clock clock = const Clock.system(),
  }) {
    final startup = StartupIssues();
    final outbox = app.outboxOf<D>();
    if (outbox == null) startup.setting('effects.outbox', const Required(), 'the app has no outbox store.');
    if (app.work == null) startup.setting('work', const Required(), 'the app has no unit of work.');
    return startup.finish(
      () => OutboxRelay<R, D>(
        root: app.root,
        work: app.work!,
        outbox: outbox!,
        effects: app.effectRegistry,
        batch: batch,
        lease: lease,
        eagerGrace: eagerGrace,
        retry: retry,
        clock: clock,
        logger: app.observability.logger(),
        spans: app.observability.spans,
      ),
    );
  }

  /// The root of the app. Each work begins from it.
  final R root;

  /// The unit of work of the app.
  final UnitOfWork<R, D> work;

  /// Gives the outbox store from the dependencies of a work.
  final OutboxStore Function(D deps) outbox;

  /// The effect routes of the app. The relay finds the route of an entry by its type.
  final EffectRegistry<D> effects;

  /// The maximum number of entries in one claim.
  final int batch;

  /// How long a claim holds an entry.
  final Duration lease;

  /// How long the relay waits before it claims an eager entry.
  final Duration eagerGrace;

  /// The attempts and the backoff for a route that has no `retry` of its own.
  final RetryPolicy retry;

  /// The default [retry]: 10 attempts, and a wait from 30 seconds to one hour.
  static const defaultRetry = RetryPolicy(
    maxAttempts: 10,
    backoff: Backoff.exponential(first: Duration(seconds: 30), max: Duration(hours: 1)),
  );

  /// The clock for the due time of a retry and for the deadline of a handler.
  final Clock clock;

  /// The logger of the relay. The logger of each effect has the fields of the request that recorded it.
  final Logger logger;

  /// The export that gets the span of each delivery. The span links to the server span of the request.
  final SpanExport spans;

  /// Claims one batch of entries and delivers each entry, one at a time, in the sequence of the claim.
  ///
  /// For each entry, the relay does these steps in one work:
  ///
  /// 1. Finds the outbox route with the type of the entry.
  /// 2. Parses the Data of the entry with the contract of the route.
  /// 3. Runs the handler of the route.
  /// 4. Records the entry as delivered.
  ///
  /// If a step fails, the work rolls back. Then the relay records the failure with `retryLater` or `dead` in a new
  /// work. If an entry with an `orderingKey` fails, the relay does not deliver the next entries with that key in the
  /// batch. Their lease ends, and a relay claims them again.
  ///
  /// The lease starts at the claim. If the lease ends before the relay starts an entry, the relay does not deliver
  /// the entry or the entries after it. Another relay can claim them. The report does not count them. Each
  /// handler gets the end of the lease as its deadline.
  ///
  /// If the claim fails, gives `Fail` with its issues. Else gives `Pass` with the report. This method does not throw.
  Future<Checked<RelayReport>> runOnce() async {
    final leaseEnds = clock.now().add(lease);
    final claimed = await _inWork(
      'outbox_relay',
      (deps) => outbox(deps).claim(limit: batch, lease: lease, eagerGrace: eagerGrace),
    );
    switch (claimed) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: final entries):
        final batch = _Batch();
        await _deliverAll(batch, entries, leaseEnds: leaseEnds);
        return Pass(batch.report(entries.length));
    }
  }

  /// Delivers the [entries] in sequence, and adds each result to the [batch].
  ///
  /// After the end of the lease, another relay can claim an entry. Thus the relay stops, so no entry goes out two
  /// times. After a failure, the relay skips the next entries with the same `orderingKey`.
  Future<void> _deliverAll(_Batch batch, List<OutboxEntry> entries, {required DateTime leaseEnds}) async {
    for (final entry in entries) {
      if (!clock.now().isBefore(leaseEnds)) return;
      final envelope = entry.envelope;
      if (envelope.orderingKey case final key? when batch.stopped.contains(key)) continue;
      final route = effects.routeNamed(envelope.type);
      switch (await _deliver(entry, route, deadline: leaseEnds)) {
        case _Delivered():
          batch.delivered.add(envelope.effectId);
        case _Failed(:final issues, :final retryable):
          batch.failures[envelope.effectId] = issues;
          if (envelope.orderingKey case final key?) batch.stopped.add(key);
          await _recordFailure(batch, entry, (issues: issues, retryable: retryable, policy: route?.retry ?? retry));
      }
    }
  }

  /// Records the failure of the [entry] in a new work.
  ///
  /// If the issues are retryable and attempts remain, the entry is due again after the backoff of the policy. Else
  /// the entry is dead, and its id goes into the [batch].
  Future<void> _recordFailure(
    _Batch batch,
    OutboxEntry entry,
    ({Issues issues, bool retryable, RetryPolicy policy}) failure,
  ) async {
    final (:issues, :retryable, :policy) = failure;
    final envelope = entry.envelope;
    if (retryable && entry.attempt < policy.attempts) {
      final at = clock.now().add(policy.backoff.delay(entry.attempt));
      await _inWork(
        envelope.requestId,
        (deps) => outbox(deps).retryLater(envelope.effectId, at: at, issues: issues, attempt: entry.attempt),
      );
      return;
    }
    final recorded = await _inWork(
      envelope.requestId,
      (deps) => outbox(deps).dead(envelope.effectId, issues: issues, attempt: entry.attempt),
    );
    if (recorded is Pass) batch.dead.add(envelope.effectId);
  }

  /// Runs [runOnce] again and again, until [stop] completes.
  ///
  /// After a batch with no entries, or after a failed claim, the relay waits for [idle]. After a batch with entries,
  /// the relay claims the next batch at once. The relay gives the result of each batch to [onBatch], for example to
  /// write it to the log. This method does not throw. If [onBatch] throws, the relay stops and the future completes
  /// with the error.
  ///
  /// Each event of [wake] ends the wait, for example a notification of the database that an entry committed. An
  /// event during a batch makes the relay claim again after the batch. If an event is lost, the relay finds the
  /// entry after [idle].
  Future<void> runForever({
    Duration idle = const Duration(seconds: 2),
    Future<void>? stop,
    void Function(Checked<RelayReport> result)? onBatch,
    Stream<void>? wake,
  }) async {
    final waker = _Waker(stop, wake);
    try {
      while (await waker.next()) {
        final result = await runOnce();
        onBatch?.call(result);
        if (result case Pass(:final value) when value.claimed > 0) continue;
        await waker.wait(idle);
      }
    } finally {
      await waker.close();
    }
  }

  @override
  String toString() => 'OutboxRelay(batch: $batch, lease: $lease)';
}
