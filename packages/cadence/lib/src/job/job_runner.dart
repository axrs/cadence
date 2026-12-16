/// Runs one attempt of a job in its own unit of work.
library;

import 'dart:async';

import 'package:cadence_contract/cadence_contract.dart';

import '../app/app.dart';
import '../effect/effect_registry.dart';
import '../effect/effect_settler.dart';
import '../effect/effects.dart';
import '../effect/outbox_store.dart';
import '../operation/operation_store.dart';
import '../support/clock.dart';
import '../telemetry/logger.dart';
import '../telemetry/spans.dart';
import '../trace/span_context.dart';
import '../work/unit_of_work.dart';
import '../work/work_options.dart';
import 'job.dart';
import 'job_id.dart';
import 'job_store.dart';

part 'job_result.dart';
part 'job_scheduler.dart';
part 'operation_progress.dart';
part 'job_attempt.dart';
part 'job_work.dart';

/// Runs the attempts of the jobs of an app. Each attempt has its own unit of work (`WorkScope.attempt`).
///
/// For one attempt, the runner does these steps:
///
/// 1. It finds the job by its name, and parses the input with the contract of the job.
/// 2. It begins a work, unless the scope of the job is `WorkScope.none`.
/// 3. It makes the handler from the dependencies of the work, and runs it before the timeout of the job.
/// 4. If the handler gives `Pass`, it adds the outbox effects in the work, and commits the work.
/// 5. If the handler gives `Fail`, throws or does not finish in time, it rolls back the work and discards the effects.
///
/// After a commit, the runner gives the `afterCommit` effects to their handlers. The relay delivers the outbox
/// effects, also the eager ones. The runner does not retry: the caller decides from the [JobAttempt]. This class
/// does not throw.
final class JobRunner<R, D> {
  /// Makes the runner.
  ///
  /// - [maxEffects]: the maximum number of effects that one attempt can record. An attempt with more effects fails
  ///   with `TooLarge` (items) at `/effects`, so one attempt does not write a very large transaction.
  /// - [store]: gives the job store from the dependencies of a work. [runOnce] and [run] need it.
  /// - [lease]: how long a claim holds a job. Make it longer than the longest timeout of the jobs.
  JobRunner({
    required this.root,
    required this.jobs,
    required this.effects,
    this.work,
    this.outbox,
    this.unbound,
    this.store,
    OperationStore Function(D deps)? operations,
    this.clock = const Clock.system(),
    this.maxEffects = defaultMaxEffects,
    this.lease = const Duration(minutes: 5),
    Logger? logger,
    this.spans = const SpanExport.none(),
  }) : logger = logger ?? Logger.none(),
       operationsBuilder = operations;

  /// Makes a runner with the root, the work, the outbox, the effects, the jobs and the job store of [app].
  ///
  /// The default lease is the longest timeout of the jobs, and one minute more.
  static JobRunner<R, D> of<R, D>(
    App<R, D> app, {
    Clock clock = const Clock.system(),
    int? maxEffects,
    Duration? lease,
  }) => .new(
    root: app.root,
    jobs: app.jobRegistry,
    effects: app.effectRegistry,
    work: app.work,
    outbox: app.outboxOf<D>(),
    unbound: app.unboundOf<R, D>(),
    store: app.jobStoreOf<D>(),
    operations: app.operationsOf<D>(),
    clock: clock,
    maxEffects: maxEffects ?? app.maxEffects,
    logger: app.observability.logger(),
    spans: app.observability.spans,
    lease:
        lease ??
        (app.jobRegistry.jobs.fold<Duration>(
              Duration.zero,
              (longest, job) => job.timeout > longest ? job.timeout : longest,
            ) +
            const Duration(minutes: 1)),
  );

  /// The default maximum number of effects of one attempt.
  static const defaultMaxEffects = EffectSettler.defaultMaxEffects;

  /// The root of the app. Each work begins from it.
  final R root;

  /// The jobs of the app.
  final JobRegistry<D> jobs;

  /// The effect routes of the app.
  final EffectRegistry<D> effects;

  /// The unit of work of the app, or `null`.
  final UnitOfWork<R, D>? work;

  /// Gives the outbox store from the dependencies of a work, or `null`.
  final OutboxStore Function(D deps)? outbox;

  /// Makes the dependencies outside a work, or `null`.
  final D Function(R root)? unbound;

  /// The source of the current time.
  final Clock clock;

  /// The logger of the runner. The logger of each attempt has the fields of the request that enqueued the job.
  final Logger logger;

  /// The export that gets the span of each attempt. The span links to the span that enqueued the job.
  final SpanExport spans;

  /// The maximum number of effects of one attempt.
  final int maxEffects;

  /// Settles the effects of each attempt. The app uses a settler of the same kind for each request.
  late final EffectSettler<D> _settler = .new(effects, maxEffects: maxEffects);

  /// Gives the job store from the dependencies of a work, or `null`.
  final JobStore Function(D deps)? store;

  /// How long a claim holds a job.
  final Duration lease;

  /// Gives the store of the long-running operations from the dependencies of a work, or `null`.
  ///
  /// If the store has an operation with the id of a job, the runner writes its state:
  ///
  /// - `running` at the start of an attempt.
  /// - The progress of the job.
  /// - The final state, in the work that records the result of the job.
  final OperationStore Function(D deps)? operationsBuilder;

  /// Claims a maximum of [limit] due jobs of [queue], and runs one attempt of each, one after the other.
  ///
  /// The lease starts at the claim. The runner starts a job after the first only if the timeout of the job ends
  /// before the lease. Else the runner does not run that job or the jobs after it, because another worker can claim
  /// them while the job runs. The report does not have them.
  ///
  /// If the runner has no [store], or the claim fails, gives `Fail`. Else gives the result of each job that ran. This
  /// method does not throw.
  Future<Checked<JobReport>> runOnce({JobQueue queue = .standard, int limit = 10}) async {
    final leaseEnds = clock.now().add(lease);
    final claimed = await _inWork('job_worker', (store) => store.claim(queue: queue.name, limit: limit, lease: lease));
    return switch (claimed) {
      Fail(:final issues) => Fail(issues),
      Pass(value: final jobs) => Pass(JobReport(await _runAll(jobs, leaseEnds: leaseEnds))),
    };
  }

  /// Enqueues the due slots of each scheduled job, in one work.
  ///
  /// For each `ScheduledJob`, the scheduler does these steps:
  ///
  /// 1. It finds the last slot in the store with `JobStore.lastScheduled`. If the store has no slot, the job starts
  ///    now, and the scheduler does not run the old slots.
  /// 2. It finds the slots after the last slot, to now, with the catch-up rule of the job. A slot that is older than
  ///    [grace] is missed.
  /// 3. If the run of the last slot is not finished, it applies the overlap rule of the job. `Overlap.skip` records
  ///    each slot as cancelled, and `Overlap.queue` enqueues nothing until the run is finished.
  /// 4. It enqueues each slot, the oldest first, with the id `ScheduledJob.slotId` and the due time of the slot.
  ///
  /// The store ignores a second job with the same id, so two schedulers enqueue each slot one time. If the runner
  /// has no [store], or a call to the store fails, gives `Fail`, and the work rolls back. This method does not throw.
  Future<Checked<ScheduleReport>> schedule({Duration grace = const Duration(minutes: 1)}) =>
      _inWork('job_scheduler', (store) async {
        final now = clock.now().toUtc();
        final slots = <ScheduledSlot>[];
        for (final job in jobs.jobs.whereType<ScheduledJob<D>>()) {
          switch (await _scheduleJob(store, job, (now: now, recent: now.subtract(grace)))) {
            case Fail(:final issues):
              return Fail(issues);
            case Pass(:final value):
              slots.addAll(value);
          }
        }
        return Pass(ScheduleReport(slots));
      });

  /// Gives the first slot of all the scheduled jobs after [after], or `null` if there is no slot.
  ///
  /// A scheduler can wait until this time before it calls [schedule] again.
  DateTime? nextSlot(DateTime after) {
    DateTime? first;
    for (final job in jobs.jobs.whereType<ScheduledJob<D>>()) {
      final slot = job.schedule.next(after);
      if (slot != null && (first == null || slot.isBefore(first))) first = slot;
    }
    return first;
  }

  /// Runs one attempt of the [claimed] job, and records the result in the job store.
  ///
  /// - A passed attempt records `done`, `cancelled` or a requeue in the work of the attempt.
  /// - After a failed attempt, the runner records a retry after the backoff or a dead letter in a new work.
  ///
  /// See [decide] for the rules. This method does not throw.
  Future<JobResult> run(ClaimedJob claimed) async {
    final make = store;
    if (make == null) return _noStore(claimed);
    final operation = await _startOperation(claimed.job.jobId);
    // If the caller cancelled the operation before the job ran, the job does not run.
    if (operation != null && operation.status.isFinished) return _skipCancelled(claimed);
    final record = _recordWith(make, claimed, operation);
    final attempt = await _attempt(claimed.job, claimed.attempt, record, operation: operation);
    // Wait for the last write of the progress, so the result is final when the method ends.
    await operation?.writing;
    final decision = decide(attempt);
    if (attempt.passed) return JobResult(attempt, decision, recorded: .ok);
    final recorded = await _inWorkWith(
      claimed.job.jobId,
      (deps) => _recordAndFinish(make(deps), claimed, (deps: deps, operation: operation, decision: decision)),
    );
    return JobResult(attempt, decision, recorded: recorded);
  }

  /// Decides what the store does after the [attempt].
  ///
  /// | Attempt | Next |
  /// |---|---|
  /// | `done` | [JobNext.done] |
  /// | `cancelled` | [JobNext.cancelled] |
  /// | `retryLater(after)` | [JobNext.requeued] after `after`. It does not use an attempt |
  /// | `Fail` with only retryable issues, and attempts remain | [JobNext.retried] after the backoff of the job |
  /// | Other `Fail` | [JobNext.dead] |
  ///
  /// The retryable kinds are `UpstreamFailed`, `UpstreamTimedOut`, `UpstreamUnavailable`, `DeadlineExceeded` (also
  /// a timeout), `Unavailable`, `Conflict` with the reason `concurrent_update`, and `Unexpected` (a throw).
  JobDecision decide(JobAttempt attempt) {
    final now = clock.now();
    switch (attempt.outcome) {
      case JobDone(:final note):
        return JobDecision(.done, note: note);
      case JobCancelled(:final reason):
        return JobDecision(.cancelled, note: reason);
      case JobRetryLater(:final after, :final reason):
        return JobDecision(.requeued, at: now.add(after), note: reason);
      case null:
    }
    final issues = attempt.issues!;
    final policy = jobs.named(attempt.job.name)?.retry;
    if (policy != null && attempt.attempt < policy.attempts && isRetryable(issues)) {
      return JobDecision(.retried, at: now.add(policy.backoff.delay(attempt.attempt)), issues: issues);
    }
    return JobDecision(.dead, issues: issues);
  }

  /// Whether a later attempt can pass after the [issues]: each issue is of a retryable kind.
  static bool isRetryable(Issues issues) => issues.every(
    (issue) => switch (issue.kind) {
      UpstreamFailed() ||
      UpstreamTimedOut() ||
      UpstreamUnavailable() ||
      DeadlineExceeded() ||
      Unavailable() ||
      Unexpected() => true,
      Conflict(:final reason) => reason == UnitOfWork.concurrentUpdate.reason,
      // An issue has many kinds, and an app adds its own. The other kinds share one answer.
      // ignore: avoid-wildcard-cases-with-sealed-classes
      _ => false,
    },
  );

  /// Runs the attempt [attempt] of [job], and records nothing in the job store. This method does not throw.
  ///
  /// A queue that is not a job store uses this method, for example SQS on Lambda. If the job runs a long-running
  /// operation, the runner writes its states as [run] does. The final state comes from [decide], in a new work
  /// after the attempt. If the caller cancelled the operation before the attempt, the job does not run, and the
  /// outcome is `cancelled`.
  Future<JobAttempt> attempt(QueuedJob job, {int attempt = 1}) async {
    final operation = await _startOperation(job.jobId);
    if (operation != null && operation.status.isFinished) {
      return JobAttempt(
        job: job,
        attempt: attempt,
        outcome: const JobOutcome.cancelled(reason: 'the operation is cancelled'),
      );
    }
    final result = await _attempt(job, attempt, null, operation: operation);
    if (operation != null) await _writeFinal(operation, result);
    return result;
  }

  @override
  String toString() => 'JobRunner(${jobs.jobs.length} jobs)';
}
