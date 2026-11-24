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

/// The result of one batch of an [OutboxRelay].
final class RelayReport {
  /// Makes the report.
  const RelayReport({this.claimed = 0, this.delivered = 0, this.failures = const {}, this.dead = const {}});

  /// The number of entries that the relay claimed.
  final int claimed;

  /// The number of entries that the relay delivered.
  final int delivered;

  /// The issues of each entry that the relay did not deliver, by effect id.
  ///
  /// The relay records a failure with `OutboxStore.retryLater`, or with `OutboxStore.dead` for the ids in [dead]. If
  /// that call also fails, the lease of the entry ends later, and a relay claims the entry again.
  final Map<String, Issues> failures;

  /// The ids of the entries that the relay recorded as dead. The relay does not try them again.
  final Set<String> dead;

  /// The number of entries that the relay did not deliver.
  int get failed => failures.length;

  @override
  String toString() => 'RelayReport(claimed: $claimed, delivered: $delivered, failed: $failed, dead: ${dead.length})';
}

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
    if (app.outbox == null) startup.setting('effects.outbox', const Required(), 'the app has no outbox store.');
    if (app.work == null) startup.setting('work', const Required(), 'the app has no unit of work.');
    return startup.finish(
      () => OutboxRelay<R, D>(
        root: app.root,
        work: app.work!,
        outbox: app.outbox!,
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
  final OutboxStore Function(D dependencies) outbox;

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
    final List<OutboxEntry> entries;
    switch (claimed) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        entries = value;
    }
    var delivered = 0;
    final failures = <String, Issues>{};
    final dead = <String>{};
    final stopped = <String>{};
    for (final entry in entries) {
      // After the end of the lease, another relay can claim the entry. Stop, so no entry goes out two times.
      if (!clock.now().isBefore(leaseEnds)) break;
      final envelope = entry.envelope;
      if (envelope.orderingKey case final key? when stopped.contains(key)) continue;
      final route = effects.routeNamed(envelope.type);
      final outcome = await _deliver(entry, route, deadline: leaseEnds);
      if (outcome == null) {
        delivered++;
        continue;
      }
      final (issues, retryable) = outcome;
      failures[envelope.effectId] = issues;
      final policy = route?.retry ?? retry;
      if (envelope.orderingKey case final key?) stopped.add(key);
      if (retryable && entry.attempt < policy.attempts) {
        final at = clock.now().add(policy.backoff.delay(entry.attempt));
        await _inWork(
          envelope.requestId,
          (deps) => outbox(deps).retryLater(envelope.effectId, at: at, issues: issues, attempt: entry.attempt),
        );
      } else {
        final recorded = await _inWork(
          envelope.requestId,
          (deps) => outbox(deps).dead(envelope.effectId, issues: issues, attempt: entry.attempt),
        );
        if (recorded is Pass) dead.add(envelope.effectId);
      }
    }
    return Pass(RelayReport(claimed: entries.length, delivered: delivered, failures: failures, dead: dead));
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
    var stopped = false;
    var woken = false;
    final ended = Completer<void>();
    Completer<void>? signal;
    unawaited(
      stop?.whenComplete(() {
        stopped = true;
        if (!ended.isCompleted) ended.complete();
      }),
    );
    final subscription = wake?.listen(
      (_) {
        woken = true;
        signal?.complete();
        signal = null;
      },
      // A failure of the signal does not stop the relay. The relay then claims after each wait of [idle].
      onError: (Object _) {},
    );
    try {
      while (true) {
        // Let the stop signal arrive before each batch.
        await Future<void>.delayed(.zero);
        if (stopped) break;
        woken = false;
        final result = await runOnce();
        onBatch?.call(result);
        final busy = switch (result) {
          Pass(:final value) => value.claimed > 0,
          Fail() => false,
        };
        if (!busy && !woken) {
          final next = signal = Completer<void>();
          await Future.any([Future<void>.delayed(idle), ended.future, next.future]);
          signal = null;
        }
      }
    } finally {
      await subscription?.cancel();
    }
  }

  /// Delivers the [entry] with the [route]. Gives `null` if the delivery passed.
  ///
  /// Else gives the issues, and whether a later attempt can pass.
  Future<(Issues, bool)?> _deliver(OutboxEntry entry, EffectRoute<D>? route, {required DateTime deadline}) async {
    final envelope = entry.envelope;
    if (route == null || route.delivery != .outbox) {
      final missing = StateError('No outbox route has the name ${envelope.type}. Register the effect.');
      return (Issues.single(Unexpected(missing)), false);
    }
    final Object effect;
    switch (route.decode(envelope.data)) {
      case Fail(:final issues):
        return (issues, false);
      case Pass(:final value):
        effect = value;
    }
    final started = clock.now();
    final span = SpanContext.of(null);
    final ctx = EffectContext(
      effectId: envelope.effectId,
      type: route.name,
      attempt: entry.attempt,
      requestId: envelope.requestId,
      traceId: envelope.traceId,
      traceparent: span.traceparent,
      recordedAt: envelope.recordedAt,
      deadline: deadline,
      logger: logger,
    );
    var thrown = false;
    final result = await _inWork(envelope.requestId, (deps) async {
      try {
        if (await route.handle(effect, ctx, deps) case Fail(:final issues)) return Fail<void>(issues);
      } on Object {
        thrown = true;
        rethrow;
      }
      // If another relay claimed the entry after the lease ended, the store refuses, and the work rolls back.
      return outbox(deps).delivered(envelope.effectId, attempt: entry.attempt);
    });
    _recordSpan(span, envelope, entry.attempt, started, failed: result is Fail);
    return switch (result) {
      Pass() => null,
      Fail(:final issues) => (issues, thrown || issues.every(_retryable)),
    };
  }

  /// Records the span of one delivery of the [envelope] to [spans]. The span links to the span of the request.
  void _recordSpan(SpanContext span, EffectEnvelope envelope, int attempt, DateTime started, {required bool failed}) {
    final request = SpanContext.parse(envelope.traceparent);
    try {
      spans.record(
        Span(
          name: 'cadence.effect.deliver ${envelope.type}',
          kind: .producer,
          traceId: span.traceId,
          spanId: span.spanId,
          start: started,
          end: clock.now(),
          error: failed,
          attributes: {
            'cadence.effect': envelope.type,
            'cadence.effect_id': envelope.effectId,
            'cadence.attempt': attempt,
            'cadence.request_id': envelope.requestId,
          },
          links: [if (request != null) SpanLink(request.traceId, request.spanId)],
        ),
      );
    } on Object {
      // Drop the span. A span must not stop the delivery.
    }
  }

  /// Whether a later attempt can pass after the [issue].
  static bool _retryable(Issue issue) => switch (issue.kind) {
    UpstreamFailed() || UpstreamTimedOut() || UpstreamUnavailable() || DeadlineExceeded() || Unavailable() => true,
    Conflict(:final reason) => reason == UnitOfWork.concurrentUpdate.reason,
    // An issue has many kinds, and an app adds its own. The other kinds share one answer.
    // ignore: avoid-wildcard-cases-with-sealed-classes
    _ => false,
  };

  /// Runs [body] in a new work. If [body] gives `Pass`, commits the work. Else rolls back the work.
  ///
  /// If [body] throws, the work rolls back, and the result is `Fail` with `Unexpected`. This method does not throw.
  Future<Checked<T>> _inWork<T>(String requestId, Future<Checked<T>> Function(D dependencies) body) async {
    final Work<D> begun;
    switch (await work.begin(root, requestId: requestId)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        begun = value;
    }
    Checked<T> result;
    try {
      result = await Work.runIn(begun, () => body(begun.dependencies));
    } on Object catch (error, stackTrace) {
      result = Fail(Issues.single(Unexpected(error, stackTrace)));
    }
    try {
      if (result is Fail<T>) {
        await begun.rollback();
        return result;
      }
      return switch (await begun.commit()) {
        Fail(:final issues) => Fail(issues),
        Pass() => result,
      };
    } on Object catch (error, stackTrace) {
      return Fail(Issues.single(Unexpected(error, stackTrace)));
    }
  }

  @override
  String toString() => 'OutboxRelay(batch: $batch, lease: $lease)';
}
