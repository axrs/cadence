/// The built-in job that runs the outbox relay.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../effect/effect_registry.dart';
import '../effect/outbox_relay.dart';
import '../effect/outbox_store.dart';
import '../support/retry_policy.dart';
import '../work/unit_of_work.dart';
import '../work/work_options.dart';
import 'job.dart';

/// The options of the built-in job that runs the outbox relay.
///
/// `App.build` adds the job if the app has jobs, a job store, an outbox and a unit of work. Give
/// `App.build(effects: EffectHandling(relay: null))` to run the relay in another way, for example with `OutboxRelay.runForever`.
final class RelayJobOptions {
  /// Makes the options.
  ///
  /// - [every]: the time between two runs. Each run is also limited to this time.
  /// - [batch], [lease], [eagerGrace] and [retry]: the options of the `OutboxRelay`.
  const RelayJobOptions({
    this.every = const Duration(minutes: 1),
    this.batch = 50,
    this.lease = const Duration(minutes: 2),
    this.eagerGrace = const Duration(seconds: 30),
    this.retry = OutboxRelay.defaultRetry,
  });

  /// The name of the job.
  static const name = 'cadence.outbox_relay';

  /// The queue of the job. The relay has its own queue, so it does not wait for the jobs of the app.
  static const queue = JobQueue('cadence.outbox');

  /// The time between two runs.
  final Duration every;

  /// The maximum number of entries in one claim.
  final int batch;

  /// How long a claim holds an entry.
  final Duration lease;

  /// How long the relay waits before it claims an eager entry.
  final Duration eagerGrace;

  /// The attempts and the backoff for an effect route that has no `retry` of its own.
  final RetryPolicy retry;

  @override
  String toString() => 'RelayJobOptions(every: $every, batch: $batch)';
}

/// Makes the built-in job that runs the outbox relay with the [options].
///
/// Each run claims and delivers batches until a batch is empty, or until half of its time is used. The job does not
/// try a failed run again, because the next slot runs soon. A run does not start while the last run is not
/// finished, and the job does not run missed slots.
ScheduledJob<D> outboxRelayJob<R, D>({
  required R root,
  required UnitOfWork<R, D> work,
  required OutboxStore Function(D deps) outbox,
  required EffectRegistry<D> effects,
  required RelayJobOptions options,
}) => .new(
  name: RelayJobOptions.name,
  schedule: Schedule.every(options.every),
  create: (_) => OutboxRelayHandler<R, D>(root: root, work: work, outbox: outbox, effects: effects, options: options),
  catchUp: .none,
  retry: const RetryPolicy.none(),
  timeout: options.every,
  queue: RelayJobOptions.queue,
  work: const WorkOptions(scope: .none),
);

/// The handler of the built-in job that runs the outbox relay.
///
/// The relay begins a unit of work for each claim and for each entry, so the job itself has no unit of work.
final class OutboxRelayHandler<R, D> extends JobHandler<DateTime> {
  /// Makes the handler.
  const OutboxRelayHandler({
    required this.root,
    required this.work,
    required this.outbox,
    required this.effects,
    required this.options,
  });

  /// The root of the app.
  final R root;

  /// The unit of work of the app.
  final UnitOfWork<R, D> work;

  /// Gives the outbox store from the dependencies of a work.
  final OutboxStore Function(D deps) outbox;

  /// The effect routes of the app.
  final EffectRegistry<D> effects;

  /// The options of the relay.
  final RelayJobOptions options;

  @override
  Future<Checked<JobOutcome>> run(DateTime job, JobContext ctx) async {
    final relay = _relayOf(ctx);
    final start = ctx.clock.now();
    final stopAt = start.add(ctx.deadline.difference(start) ~/ 2);
    var totals = (batches: 0, delivered: 0, failed: 0, dead: 0);
    while (true) {
      final RelayReport report;
      switch (await relay.runOnce()) {
        case Fail(:final issues):
          // If no batch passed, the run failed. Else keep the result of the batches that passed.
          return totals.batches == 0 ? Fail(issues) : Pass(_done(ctx, totals));
        case Pass(:final value):
          report = value;
      }
      totals = _add(totals, report);
      if (report.claimed == 0 || !ctx.clock.now().isBefore(stopAt)) break;
    }
    return Pass(_done(ctx, totals));
  }

  /// Gives the relay of the outbox for one run, with the clock of the [ctx].
  OutboxRelay<R, D> _relayOf(JobContext ctx) => OutboxRelay<R, D>(
    root: root,
    work: work,
    outbox: outbox,
    effects: effects,
    batch: options.batch,
    lease: options.lease,
    eagerGrace: options.eagerGrace,
    retry: options.retry,
    clock: ctx.clock,
  );

  /// Gives the [totals] with the counts of the [report] of one more batch.
  static _Totals _add(_Totals totals, RelayReport report) => (
    batches: totals.batches + 1,
    delivered: totals.delivered + report.delivered,
    failed: totals.failed + report.failed,
    dead: totals.dead + report.dead.length,
  );

  static JobOutcome _done(JobContext ctx, _Totals totals) {
    final (:batches, :delivered, :failed, :dead) = totals;
    ctx
      ..note('batches', batches)
      ..note('delivered', delivered)
      ..note('failed', failed)
      ..note('dead', dead);
    return JobOutcome.done(note: 'delivered $delivered, failed $failed, dead $dead');
  }

  @override
  String toString() => 'OutboxRelayHandler(${options.every})';
}

/// The totals of the batches of one run of the relay.
typedef _Totals = ({int batches, int delivered, int failed, int dead});
