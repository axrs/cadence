/// The relay that delivers the entries of the outbox.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../app/app.dart';
import '../app/startup_issues.dart';
import '../support/clock.dart';
import '../support/retry_policy.dart';
import '../work/unit_of_work.dart';
import 'effect_registry.dart';
import 'outbox_store.dart';

/// The result of one batch of an [OutboxRelay].
final class RelayReport {
  /// Makes the report.
  const RelayReport({this.claimed = 0, this.delivered = 0, this.failures = const {}});

  /// The number of entries that the relay claimed.
  final int claimed;

  /// The number of entries that the relay delivered.
  final int delivered;

  /// The issues of each entry that the relay did not deliver, by effect id.
  ///
  /// The relay records each failure with `OutboxStore.retryLater`. If that call also fails, the lease of the entry
  /// ends later, and a relay claims the entry again.
  final Map<String, Issues> failures;

  /// The number of entries that the relay did not deliver.
  int get failed => failures.length;

  @override
  String toString() => 'RelayReport(claimed: $claimed, delivered: $delivered, failed: $failed)';
}

/// Delivers the entries of the outbox, with the same root, work and effect registry as the app.
///
/// The relay claims a batch of entries in one work. Then it delivers each entry in its own work. The handler of the
/// effect and the `delivered` record commit together, and a failure rolls back only its own entry. If a delivery
/// fails, the entry is pending again, and due after the [backoff] for its attempt.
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
  /// - [lease]: how long a claim holds an entry. If the relay stops, an other relay claims the entry after the lease.
  /// - [eagerGrace]: how long the relay waits before it claims an eager entry. The app delivers it in this time.
  /// - [backoff]: the wait before the next attempt, after a failed attempt.
  OutboxRelay({
    required this.root,
    required this.work,
    required this.outbox,
    required this.effects,
    this.batch = 50,
    this.lease = const Duration(minutes: 2),
    this.eagerGrace = const Duration(seconds: 30),
    this.backoff = const Backoff.exponential(first: Duration(seconds: 30), max: Duration(hours: 1)),
    this.clock = const Clock.system(),
  });

  /// Makes a relay with the root, the work, the outbox and the effects of [app].
  ///
  /// If the app has no outbox, gives `Fail` with `Required` at `/settings/outbox`. If the app has no unit of work,
  /// gives `Fail` with `Required` at `/settings/work`.
  static Checked<OutboxRelay<R, D>> of<R, D>(
    App<R, D> app, {
    int batch = 50,
    Duration lease = const Duration(minutes: 2),
    Duration eagerGrace = const Duration(seconds: 30),
    Backoff backoff = const Backoff.exponential(first: Duration(seconds: 30), max: Duration(hours: 1)),
    Clock clock = const Clock.system(),
  }) {
    final startup = StartupIssues();
    if (app.outbox == null) startup.setting('outbox', const Required(), 'the app has no outbox store');
    if (app.work == null) startup.setting('work', const Required(), 'the app has no unit of work');
    return startup.finish(
      () => OutboxRelay<R, D>(
        root: app.root,
        work: app.work!,
        outbox: app.outbox!,
        effects: app.effects,
        batch: batch,
        lease: lease,
        eagerGrace: eagerGrace,
        backoff: backoff,
        clock: clock,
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

  /// The wait before the next attempt, after a failed attempt.
  final Backoff backoff;

  /// The clock for the due time of a retry and for the deadline of a handler.
  final Clock clock;

  /// Claims one batch of entries and delivers each entry, one at a time.
  ///
  /// For each entry, the relay does these steps in one work:
  ///
  /// 1. Finds the outbox route with the type of the entry.
  /// 2. Parses the Data of the entry with the contract of the route.
  /// 3. Runs the handler of the route.
  /// 4. Records the entry as delivered.
  ///
  /// If a step fails, the work rolls back. Then the relay records the failure with `retryLater` in a new work.
  /// If the claim fails, gives `Fail` with its issues. Else gives `Pass` with the report. This method does not throw.
  Future<Checked<RelayReport>> runOnce() async {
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
    for (final entry in entries) {
      final envelope = entry.envelope;
      switch (await _inWork(envelope.requestId, (deps) => _deliver(entry, deps))) {
        case Pass():
          delivered++;
        case Fail(:final issues):
          failures[envelope.effectId] = issues;
          final at = clock.now().add(backoff.delay(entry.attempt));
          await _inWork(
            envelope.requestId,
            (deps) => outbox(deps).retryLater(envelope.effectId, at: at, issues: issues),
          );
      }
    }
    return Pass(RelayReport(claimed: entries.length, delivered: delivered, failures: failures));
  }

  /// Delivers the [entry] with the [dependencies] of the current work.
  Future<Checked<void>> _deliver(OutboxEntry entry, D dependencies) async {
    final envelope = entry.envelope;
    final route = effects.routeNamed(envelope.type);
    if (route == null || route.delivery != EffectDelivery.outbox) {
      return Fail(
        Issues.single(Unexpected(StateError('No outbox route has the name ${envelope.type}. Register the effect.'))),
      );
    }
    final Object effect;
    switch (route.decode(envelope.data)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        effect = value;
    }
    final ctx = EffectContext(
      effectId: envelope.effectId,
      type: route.name,
      attempt: entry.attempt,
      requestId: envelope.requestId,
      traceId: envelope.traceId,
      recordedAt: envelope.recordedAt,
      deadline: clock.now().add(lease),
    );
    if (await route.handle(effect, ctx, dependencies) case Fail(:final issues)) return Fail(issues);
    return outbox(dependencies).delivered(envelope.effectId);
  }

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
