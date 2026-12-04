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

  /// Delivers the [entry] with the [route]. Gives `_Delivered`, or `_Failed` with the issues.
  Future<_Delivery> _deliver(OutboxEntry entry, EffectRoute<D>? route, {required DateTime deadline}) async {
    switch (_decode(entry.envelope, route)) {
      case Fail(:final issues):
        return _Failed(issues, retryable: false);
      case Pass(value: (final route, final effect)):
        final (started, span) = (clock.now(), SpanContext.of(null));
        final ctx = _contextOf(entry, route.name, span: span, deadline: deadline);
        final (result, thrown) = await _handleIn(entry, (route, effect), ctx);
        _recordSpan(span, entry, started: started, failed: result is Fail);
        return switch (result) {
          Pass() => const _Delivered(),
          Fail(:final issues) => _Failed(issues, retryable: thrown || issues.every(_retryable)),
        };
    }
  }

  /// Gives the outbox [route] of the [envelope] and its parsed effect. A missing route, or Data that does not
  /// parse, gives a `Fail`.
  Checked<(EffectRoute<D>, Object)> _decode(EffectEnvelope envelope, EffectRoute<D>? route) {
    if (route == null || route.delivery != .outbox) {
      final missing = StateError('No outbox route has the name ${envelope.type}. Register the effect.');
      return Fail(Issues.single(Unexpected(missing)));
    }
    return route.decode(envelope.data).map((effect) => (route, effect));
  }

  /// Gives the context of the handler for the [entry] of the effect [type].
  EffectContext _contextOf(OutboxEntry entry, String type, {required SpanContext span, required DateTime deadline}) {
    final envelope = entry.envelope;
    return EffectContext(
      effectId: envelope.effectId,
      type: type,
      attempt: entry.attempt,
      requestId: envelope.requestId,
      traceId: envelope.traceId,
      traceparent: span.traceparent,
      recordedAt: envelope.recordedAt,
      deadline: deadline,
      logger: logger,
    );
  }

  /// Runs the handler of the [route] in a new work, and records the entry as delivered in the same work.
  ///
  /// Gives the result, and `true` if the handler threw. If another relay claimed the entry after the lease ended,
  /// the store refuses, and the work rolls back.
  Future<(Checked<void>, bool)> _handleIn(OutboxEntry entry, (EffectRoute<D>, Object) route, EffectContext ctx) async {
    final (handler, effect) = route;
    var thrown = false;
    final result = await _inWork(entry.envelope.requestId, (deps) async {
      try {
        if (await handler.handle(effect, ctx, deps) case Fail(:final issues)) return Fail<void>(issues);
      } on Object {
        thrown = true;
        rethrow;
      }
      return outbox(deps).delivered(entry.envelope.effectId, attempt: entry.attempt);
    });
    return (result, thrown);
  }

  /// Records the span of one delivery of the [entry] to [spans]. The span links to the span of the request.
  void _recordSpan(SpanContext span, OutboxEntry entry, {required DateTime started, required bool failed}) {
    try {
      spans.record(_spanOf(span, entry, started: started, failed: failed));
    } on Object {
      // Drop the span. A span must not stop the delivery.
    }
  }

  /// Gives the span of one delivery of the [entry].
  Span _spanOf(SpanContext span, OutboxEntry entry, {required DateTime started, required bool failed}) {
    final envelope = entry.envelope;
    final request = SpanContext.parse(envelope.traceparent);
    return Span(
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
        'cadence.attempt': entry.attempt,
        'cadence.request_id': envelope.requestId,
      },
      links: [if (request != null) SpanLink(request.traceId, request.spanId)],
    );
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
  Future<Checked<T>> _inWork<T>(String requestId, Future<Checked<T>> Function(D deps) body) async {
    switch (await work.begin(root, requestId: requestId)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: final begun):
        return _settle(begun, await _run(begun, body));
    }
  }

  /// Runs [body] in the work [begun]. If [body] throws, gives `Fail` with `Unexpected`.
  static Future<Checked<T>> _run<T, D>(Work<D> begun, Future<Checked<T>> Function(D deps) body) async {
    try {
      return await Work.runIn(begun, () => body(begun.deps));
    } on Object catch (error, stackTrace) {
      return Fail(Issues.single(Unexpected(error, stackTrace)));
    }
  }

  /// Commits the work [begun] if the [result] is a `Pass`. Else rolls back the work.
  static Future<Checked<T>> _settle<T, D>(Work<D> begun, Checked<T> result) async {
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

/// The results of the entries of one batch of an [OutboxRelay].
final class _Batch {
  /// The ids of the entries that the relay delivered.
  final List<String> delivered = [];

  /// The issues of each entry that the relay did not deliver, by effect id.
  final Map<String, Issues> failures = {};

  /// The ids of the entries that the relay recorded as dead.
  final Set<String> dead = {};

  /// The ordering keys of the entries that failed. The relay skips the next entries with these keys.
  final Set<String> stopped = {};

  /// Gives the report of the batch, for the number of [claimed] entries.
  RelayReport report(int claimed) =>
      RelayReport(claimed: claimed, delivered: delivered.length, failures: failures, dead: dead);
}

/// Ends the wait of [OutboxRelay.runForever] between two batches: at the stop, or at an event of the wake stream.
final class _Waker {
  _Waker(Future<void>? stop, Stream<void>? wake) {
    unawaited(stop?.whenComplete(_end));
    // A failure of the signal does not stop the relay. The relay then claims after each wait.
    _subscription = wake?.listen(_wake, onError: (Object _) {});
  }

  final Completer<void> _ended = Completer();

  /// The signal of the current wait, if the relay waits.
  final List<Completer<void>> _signals = [];

  /// Has an item for each event since the start of the batch.
  final List<bool> _events = [];

  late final StreamSubscription<void>? _subscription;

  /// Lets the stop signal arrive before each batch. Gives `false` if the relay must stop.
  Future<bool> next() async {
    await Future<void>.delayed(.zero);
    if (_ended.isCompleted) return false;
    _events.clear();
    return true;
  }

  /// Waits for [idle], for the stop, or for an event. An event during the batch makes the relay claim at once.
  Future<void> wait(Duration idle) async {
    if (_events.isNotEmpty) return;
    final signal = Completer<void>();
    _signals.add(signal);
    await Future.any([Future<void>.delayed(idle), _ended.future, signal.future]);
    _signals.clear();
  }

  /// Cancels the subscription to the wake stream.
  Future<void> close() async => _subscription?.cancel();

  void _end() {
    if (!_ended.isCompleted) _ended.complete();
  }

  void _wake(void _) {
    _events.add(true);
    for (final signal in _signals) {
      if (!signal.isCompleted) signal.complete();
    }
    _signals.clear();
  }
}

/// The outcome of one delivery of the relay.
sealed class _Delivery {
  const _Delivery();
}

/// The handler took the effect, and the store recorded it as delivered.
final class _Delivered extends _Delivery {
  const _Delivered();
}

/// The delivery failed with the [issues]. If [retryable] is `true`, a later attempt can pass.
final class _Failed extends _Delivery {
  const _Failed(this.issues, {required this.retryable});

  final Issues issues;
  final bool retryable;
}
