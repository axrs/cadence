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

/// The result of one attempt of a job.
///
/// The attempt has an [outcome] if the handler gave `Pass` and the work committed. Else it has [issues].
final class JobAttempt {
  /// Makes the result.
  const JobAttempt({
    required this.job,
    required this.attempt,
    this.outcome,
    this.issues,
    this.effects = const [],
    this.notes = const {},
  });

  /// The queued job.
  final QueuedJob job;

  /// The number of the attempt. The first attempt is 1.
  final int attempt;

  /// The outcome, or `null` if the attempt failed.
  final JobOutcome? outcome;

  /// The issues of a failed attempt, or `null` if the attempt passed.
  final Issues? issues;

  /// The effects that the handler recorded. If the attempt failed, the runner discarded them.
  final List<RecordedEffect> effects;

  /// The notes of the handler, from `JobContext.note`.
  final Map<String, Object?> notes;

  /// Whether the attempt passed. Then its work committed, and its effects went out.
  bool get passed => outcome != null;

  @override
  String toString() => 'JobAttempt(${job.name}, ${job.jobId}, attempt $attempt, ${outcome ?? issues ?? 'null'})';
}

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
    outbox: app.outbox,
    unbound: app.unbound,
    store: app.jobStore,
    operations: app.operationsBuilder,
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

  /// Runs the [claimed] jobs in sequence, while each job can end before the lease ends.
  Future<List<JobResult>> _runAll(List<ClaimedJob> claimed, {required DateTime leaseEnds}) async {
    final results = <JobResult>[];
    for (final (index, job) in claimed.indexed) {
      if (!_fitsLease(job, leaseEnds, first: index == 0)) break;
      results.add(await run(job));
    }
    return results;
  }

  /// Whether the [job] can start before the lease ends.
  ///
  /// After the end of the lease, another worker can claim the job. Thus a job must end before the lease ends, or it
  /// can run two times at once. The [first] job starts at the claim, and the lease is longer than its timeout.
  bool _fitsLease(ClaimedJob job, DateTime leaseEnds, {required bool first}) {
    final timeout = jobs.named(job.job.name)?.timeout ?? .zero;
    if (!first && clock.now().add(timeout).isAfter(leaseEnds)) return false;
    return clock.now().isBefore(leaseEnds);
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

  /// Enqueues the due slots of one scheduled [job]. Gives the slots with their actions.
  static Future<Checked<List<ScheduledSlot>>> _scheduleJob<D>(
    JobStore store,
    ScheduledJob<D> job,
    ({DateTime now, DateTime recent}) times,
  ) async => switch (await store.lastScheduled(job.name)) {
    Fail(:final issues) => Fail(issues),
    Pass(value: final last) => await _SlotPass(store, job, now: times.now, last: last).run(_dueSlots(job, last, times)),
  };

  /// Gives the slots of the [job] after its [last] slot, to now, with the catch-up rule of the job. The oldest slot
  /// is first. If the store has no slot, the job starts at the grace time.
  static Iterable<DateTime> _dueSlots<D>(
    ScheduledJob<D> job,
    ScheduledRun? last,
    ({DateTime now, DateTime recent}) times,
  ) {
    final (:now, :recent) = times;
    final since = last?.slot ?? recent;
    return switch (job.catchUp) {
      // The grace time limits the slots of `none`.
      .none => job.schedule.slots(since.isAfter(recent) ? since : recent, now, limit: job.maxCatchUp),
      .latestOnly => job.schedule.slots(since, now, limit: 1),
      .all => job.schedule.slots(since, now, limit: job.maxCatchUp),
    }.reversed;
  }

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

  /// Gives the result of a [claimed] job for a runner with no job store.
  static JobResult _noStore(ClaimedJob claimed) {
    final issues = Issues.single(const Required(), at: IssuePath.root / 'store');
    final attempt = JobAttempt(job: claimed.job, attempt: claimed.attempt, issues: issues);
    return JobResult(attempt, JobDecision(.dead, issues: issues), recorded: Fail(issues));
  }

  /// Records the [claimed] job as cancelled, with no run.
  Future<JobResult> _skipCancelled(ClaimedJob claimed) async {
    const reason = 'the operation is cancelled';
    const decision = JobDecision(.cancelled, note: reason);
    final recorded = await _inWork(claimed.job.jobId, (jobStore) => _record(jobStore, claimed, decision));
    final skipped = JobAttempt(
      job: claimed.job,
      attempt: claimed.attempt,
      outcome: const JobOutcome.cancelled(reason: reason),
    );
    return JobResult(skipped, decision, recorded: recorded);
  }

  /// Gives the function that records the decision for a passed handler, in the work of the attempt.
  Future<Checked<void>> Function(D deps, JobOutcome outcome) _recordWith(
    JobStore Function(D deps) make,
    ClaimedJob claimed,
    _Operation? operation,
  ) => (deps, outcome) {
    final decision = decide(JobAttempt(job: claimed.job, attempt: claimed.attempt, outcome: outcome));
    return _recordAndFinish(make(deps), claimed, (
      deps: deps,
      operation: operation,
      decision: decision,
    ), outcome: outcome);
  };

  /// Records the decision of the [claimed] job in the [store], then writes the final state of the operation.
  Future<Checked<void>> _recordAndFinish(
    JobStore store,
    ClaimedJob claimed,
    ({D deps, _Operation? operation, JobDecision decision}) step, {
    JobOutcome? outcome,
  }) async {
    final recorded = await _record(store, claimed, step.decision);
    if (recorded is Fail<void>) return recorded;
    return _finishOperation(step.deps, step.operation, step.decision, outcome: outcome);
  }

  /// Gives the function that records the progress of the [operation] of the job [jobId], or `null` if there is no
  /// operation.
  ///
  /// The function does not wait for the write. One write runs at a time, and it writes the last progress. Thus the
  /// work of the attempt can hold the only write connection of the store, and the job does not stop.
  Future<void> Function(double fraction, String? message)? _progressOf(String jobId, _Operation? operation) =>
      operation == null
      ? null
      : (fraction, message) async {
          if (operation.cancelled) return;
          final status = operation.status.to(.running, clock.now(), fraction: fraction, note: message);
          operation.status = status;
          operation.writer = _Pending(status);
          operation.writing ??= _writeProgress(jobId, operation);
        };

  /// Writes the last progress of the [operation] in a new work, until no progress waits.
  ///
  /// The store can keep a finished state, for example a cancel of the caller. Then the operation is `cancelled` for
  /// the handler, and the runner writes no more progress. A failure of the store does not stop the job.
  Future<void> _writeProgress(String jobId, _Operation operation) async {
    for (var writer = operation.writer; writer is _Pending; writer = operation.writer) {
      operation.writer = const _Idle();
      final next = writer.next;
      final written = await _inWorkWith(jobId, (deps) => operationsBuilder!(deps).update(next));
      if (written case Fail(:final issues)) {
        if (_finishedIn(issues)) {
          operation.writer = const _Cancelled();
        } else {
          logger.warn(
            'The runner did not write the progress of an operation.',
            fields: {'jobId': jobId, 'issues': logger.redaction.codes(issues)},
          );
        }
      }
    }
    operation.writing = null;
  }

  /// Whether the [issues] say that the stored operation is finished.
  static bool _finishedIn(Issues issues) => issues.any((issue) => issue.kind == OperationStore.operationFinished);

  /// If the job [jobId] runs an operation that is not finished, writes the state `running`, and gives the operation.
  /// If the operation is finished, for example cancelled, gives it with no change. If the job runs no operation,
  /// gives `null`. A failure of the store does not stop the job, so it gives `null`.
  Future<_Operation?> _startOperation(String jobId) async {
    final make = operationsBuilder;
    if (make == null) return null;
    final found = await _inWorkWith(jobId, (deps) async {
      final operationStore = make(deps);
      switch (await operationStore.find(jobId)) {
        case Fail(:final issues):
          return Fail<OperationStatus?>(issues);
        case Pass(value: null):
          return const Pass<OperationStatus?>(null);
        case Pass(value: final stored?):
          if (stored.status.isFinished) return Pass<OperationStatus?>(stored.status);
          final running = stored.status.to(.running, clock.now());
          return (await operationStore.update(running)).map((_) => running);
      }
    });
    if (found case Pass(value: final status?)) return _Operation(status);
    return null;
  }

  /// Writes the final state of the [operation] after the [decision], in the work of [deps].
  ///
  /// A job that runs again keeps the state `running`. A dead letter gives `failed` with the problem of its issues.
  /// If the caller cancelled the operation while the job ran, the operation stays `cancelled`.
  Future<Checked<void>> _finishOperation(
    D deps,
    _Operation? operation,
    JobDecision decision, {
    JobOutcome? outcome,
  }) async {
    if (operation == null) return Checked.ok;
    final next = _nextStatus(clock.now(), operation.status, decision, outcome: outcome);
    if (next == null) return Checked.ok;
    // The store keeps a finished state, for example a cancel of the caller. Then the state does not change.
    final updated = await operationsBuilder!(deps).update(next);
    if (updated case Fail(:final issues) when _finishedIn(issues)) return Checked.ok;
    if (updated is Pass) operation.status = next;
    return updated;
  }

  /// Gives the final state of an operation with the [status] after the [decision], at [now]. Gives `null` if the
  /// job runs again.
  static OperationStatus? _nextStatus(
    DateTime now,
    OperationStatus status,
    JobDecision decision, {
    JobOutcome? outcome,
  }) => switch (decision.next) {
    .done => status.to(.succeeded, now, fraction: 1, resultAt: outcome is JobDone ? outcome.location : null),
    .cancelled => status.to(.cancelled, now, note: decision.note),
    .dead => status.to(.failed, now, failure: Problem.toData(decision.issues!)),
    .requeued || .retried => null,
  };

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

  /// Records the [decision] for the job and the attempt of the [claimed] job. If another worker claimed the job
  /// after the lease ended, the store gives `Fail`, and the work of the attempt rolls back.
  static Future<Checked<void>> _record(JobStore store, ClaimedJob claimed, JobDecision decision) {
    final (jobId, attempt) = (claimed.job.jobId, claimed.attempt);
    return switch (decision.next) {
      .done => store.finish(jobId, state: .done, note: decision.note, attempt: attempt),
      .cancelled => store.finish(jobId, state: .cancelled, note: decision.note, attempt: attempt),
      .requeued => store.requeue(jobId, at: decision.at!, countsAttempt: false, attempt: attempt),
      .retried => store.requeue(jobId, at: decision.at!, issues: decision.issues, attempt: attempt),
      .dead => store.dead(jobId, issues: decision.issues!, attempt: attempt),
    };
  }

  /// Runs [body] with the job store, in a new work if the app has one. Commits after `Pass`, and rolls back after
  /// `Fail`. This method does not throw.
  Future<Checked<T>> _inWork<T>(String id, Future<Checked<T>> Function(JobStore store) body) {
    final make = store;
    if (make == null) return Future.value(Fail(Issues.single(const Required(), at: IssuePath.root / 'store')));
    return _inWorkWith(id, (deps) => body(make(deps)));
  }

  /// Runs [body] with the dependencies of a new work if the app has one, else with the unbound dependencies.
  /// Commits after `Pass`, and rolls back after `Fail`. This method does not throw.
  Future<Checked<T>> _inWorkWith<T>(String id, Future<Checked<T>> Function(D deps) body) async {
    try {
      final unit = work;
      if (unit != null) return await _inNewWork(unit, id, body);
      final deps = unbound;
      if (deps == null) return Fail(Issues.single(const Required(), at: IssuePath.root / 'unbound'));
      return await body(deps(root));
    } on Object catch (error, stackTrace) {
      return Fail(Issues.single(Unexpected(error, stackTrace)));
    }
  }

  /// Runs [body] in a new work of [unit]. Commits after `Pass`, and rolls back after `Fail` or a throw.
  Future<Checked<T>> _inNewWork<T>(UnitOfWork<R, D> unit, String id, Future<Checked<T>> Function(D deps) body) async {
    switch (await unit.begin(root, requestId: id)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: final begun):
        final result = await _runIn(begun, body);
        if (result is Fail<T>) {
          await begun.rollback();
          return result;
        }
        return switch (await begun.commit()) {
          Fail(:final issues) => Fail(issues),
          Pass() => result,
        };
    }
  }

  /// Runs [body] in the work [begun]. If [body] throws, gives `Fail` with `Unexpected`.
  static Future<Checked<T>> _runIn<T, D>(Work<D> begun, Future<Checked<T>> Function(D deps) body) async {
    try {
      return await Work.runIn(begun, () => body(begun.deps));
    } on Object catch (error, stackTrace) {
      return Fail(Issues.single(Unexpected(error, stackTrace)));
    }
  }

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

  /// Writes the final state of the [operation] after the attempt [result], in a new work. A failure goes to the log.
  Future<void> _writeFinal(_Operation operation, JobAttempt result) async {
    await operation.writing;
    final jobId = result.job.jobId;
    final finished = await _inWorkWith(
      jobId,
      (deps) => _finishOperation(deps, operation, decide(result), outcome: result.outcome),
    );
    if (finished case Fail(:final issues)) {
      logger.error(
        'The runner did not write the state of an operation.',
        fields: {'jobId': jobId, 'issues': logger.redaction.codes(issues)},
      );
    }
  }

  /// Runs one attempt. If [record] is not `null`, the runner calls it after a passed handler, in the work of the
  /// attempt and before the commit.
  Future<JobAttempt> _attempt(
    QueuedJob job,
    int attempt,
    Future<Checked<void>> Function(D deps, JobOutcome outcome)? record, {
    _Operation? operation,
  }) async {
    final (span, started) = (SpanContext.of(null), clock.now());
    final result = await _attemptIn((job: job, attempt: attempt, span: span, operation: operation, record: record));
    try {
      spans.record(_spanOf(span, result, started: started));
    } on Object {
      // Drop the span. A span must not stop the job.
    }
    return result;
  }

  /// Gives the span of the attempt [result], which started at [started].
  Span _spanOf(SpanContext span, JobAttempt result, {required DateTime started}) {
    final job = result.job;
    final link = SpanContext.parse(job.traceparent);
    return Span(
      name: 'cadence.job ${job.name}',
      kind: .consumer,
      traceId: span.traceId,
      spanId: span.spanId,
      start: started,
      end: clock.now(),
      error: !result.passed,
      attributes: {
        'cadence.job': job.name,
        'cadence.job_id': job.jobId,
        'cadence.attempt': result.attempt,
        'cadence.queue': job.queue,
        'cadence.request_id': ?job.requestId,
        if (result.issues case final issues?) 'cadence.issue_codes': logger.redaction.codes(issues),
      },
      links: [if (link != null) SpanLink(link.traceId, link.spanId)],
    );
  }

  /// Runs one attempt of [at] in the span of [at]. The effects of the attempt link to that span.
  ///
  /// A job with no definition, or with input that does not parse, fails before it runs.
  Future<JobAttempt> _attemptIn(_AttemptContext<D> at) async {
    final run = _JobRun<R, D>(this, at);
    final job = at.job;
    final definition = jobs.named(job.name);
    if (definition == null) {
      final names = [for (final job in jobs.jobs) job.name];
      return run.failed(Issues.of(Issue(NotOneOf(names), at: IssuePath.root / 'job', received: Recorded(job.name))));
    }
    return switch (definition.incoming.parse(job.input)) {
      Fail(:final issues) => run.failed(
        Issues.of(Issue(ContractViolation(definition.incoming.name, direction: .effect), causes: issues)),
      ),
      Pass(value: final input) => run.start(definition, input),
    };
  }

  /// Gives the error for the [job] that adds an outbox effect with no unit of work or no outbox.
  static StateError _noOutbox(QueuedJob job) => StateError(
    'The job ${job.name} has no unit of work or outbox, so it cannot add an outbox effect. Give it the scope attempt.',
  );

  /// Runs the handler of [running] with [input], in the zone of its work, before the timeout of the job. A throw
  /// becomes `Unexpected`, and a timeout becomes `DeadlineExceeded`.
  Future<Checked<JobOutcome>> _run(_Running<D> running, JobContext ctx, Object? input) async {
    final (:job, :deps, :work) = running;
    Future<Checked<JobOutcome>> body() => .sync(() => job.create(deps).run(input, ctx));
    try {
      final future = work == null ? body() : Work.runIn(work, body);
      return await future.timeout(job.timeout, onTimeout: () => Fail(Issues.single(const DeadlineExceeded())));
    } on Object catch (error, stackTrace) {
      return Fail(Issues.single(Unexpected(error, stackTrace)));
    }
  }

  @override
  String toString() => 'JobRunner(${jobs.jobs.length} jobs)';
}

/// What the store does with a job after an attempt.
enum JobNext {
  /// The job is complete.
  done,

  /// The handler stopped the job.
  cancelled,

  /// The handler asked to run again later. The attempt does not count.
  requeued,

  /// The attempt failed, and the job runs again after the backoff.
  retried,

  /// The job failed, and does not run again. It is a dead letter.
  dead,
}

/// The decision after an attempt: what the store does, when the job runs again, and why.
final class JobDecision {
  /// Makes the decision.
  const JobDecision(this.next, {this.at, this.issues, this.note});

  /// What the store does.
  final JobNext next;

  /// When the job is due again, for [JobNext.requeued] and [JobNext.retried]. Else `null`.
  final DateTime? at;

  /// The issues of a failed attempt, or `null`.
  final Issues? issues;

  /// The note of `done`, or the reason of `cancelled` or `retryLater`, or `null`.
  final String? note;

  @override
  String toString() => 'JobDecision(${next.name}${at == null ? '' : ' at $at'})';
}

/// The record of the runner for one claimed job. It has the `JobOutcome` of the attempt and the `JobDecision`. It
/// also has the result of the write of the decision in the job store.
final class JobResult {
  /// Makes the record.
  const JobResult(this.attempt, this.decision, {required this.recorded});

  /// The attempt.
  final JobAttempt attempt;

  /// The name of the job of the [attempt].
  String get jobName => attempt.job.name;

  /// The decision after the attempt.
  final JobDecision decision;

  /// The result of the record of the decision in the job store.
  ///
  /// If it is a `Fail`, the store did not change. The job runs again after the lease of its claim.
  final Checked<void> recorded;

  @override
  String toString() => 'JobResult($jobName, ${decision.next.name})';
}

/// The report of one [JobRunner.runOnce]: the `JobResult` of each claimed job.
final class JobReport {
  /// Makes the report.
  JobReport(List<JobResult> results) : results = List.unmodifiable(results);

  /// The `JobResult` of each claimed job, in the sequence of the claim.
  final List<JobResult> results;

  /// The number of claimed jobs.
  int get claimed => results.length;

  /// The records with the decision [next].
  List<JobResult> withNext(JobNext next) => [
    for (final result in results)
      if (result.decision.next == next) result,
  ];

  @override
  String toString() => 'JobReport(${results.length} jobs)';
}

/// What the scheduler did with a slot.
enum ScheduleAction {
  /// The scheduler enqueued the slot.
  enqueued,

  /// The run of the last slot was not finished, so the store recorded the slot as cancelled.
  skipped,

  /// The run of the last slot was not finished, so the scheduler enqueues the slot later.
  deferred,
}

/// A slot that the scheduler found, and what it did with the slot.
final class ScheduledSlot {
  /// Makes the slot.
  const ScheduledSlot(this.job, this.slot, this.action);

  /// The name of the scheduled job.
  final String job;

  /// The slot, in UTC.
  final DateTime slot;

  /// What the scheduler did.
  final ScheduleAction action;

  @override
  bool operator ==(Object other) =>
      other is ScheduledSlot && other.job == job && other.slot == slot && other.action == action;

  @override
  int get hashCode => Object.hash(job, slot, action);

  @override
  String toString() => 'ScheduledSlot($job, ${slot.toIso8601String()}, ${action.name})';
}

/// The results of one [JobRunner.schedule].
final class ScheduleReport {
  /// Makes the report.
  ScheduleReport(List<ScheduledSlot> slots) : slots = List.unmodifiable(slots);

  /// Each slot that the scheduler found, in the sequence of the jobs, the oldest slot first.
  final List<ScheduledSlot> slots;

  /// The slots that the scheduler enqueued.
  List<ScheduledSlot> get enqueued => [
    for (final slot in slots)
      if (slot.action == .enqueued) slot,
  ];

  @override
  String toString() => 'ScheduleReport(${slots.length} slots)';
}

/// The status of the operation of a job, while the runner runs the job.
final class _Operation {
  _Operation(this.status);

  OperationStatus status;

  /// The state of the writes of the progress: no progress waits, a progress waits, or the caller cancelled.
  _Writer writer = const _Idle();

  /// The write of the progress that runs, or `null`.
  Future<void>? writing;

  /// Whether the runner found that the caller cancelled the operation.
  bool get cancelled => writer is _Cancelled;

  @override
  String toString() => '_Operation($status)';
}

/// The state of the writes of the progress of an [_Operation].
sealed class _Writer {
  const _Writer();
}

/// No progress waits for its write.
final class _Idle extends _Writer {
  const _Idle();
}

/// The progress [next] waits for its write.
final class _Pending extends _Writer {
  const _Pending(this.next);

  final OperationStatus next;
}

/// The caller cancelled the operation. The runner writes no more progress.
final class _Cancelled extends _Writer {
  const _Cancelled();
}

/// The values of one attempt that the steps of the attempt read.
///
/// - `job`: the queued job.
/// - `attempt`: the number of the attempt, from 1.
/// - `span`: the span of the attempt. The effects link to it.
/// - `operation`: the operation of the job, or `null`.
/// - `record`: if not `null`, the runner calls it after a passed handler, in the work and before the commit.
typedef _AttemptContext<D> = ({
  QueuedJob job,
  int attempt,
  SpanContext span,
  _Operation? operation,
  Future<Checked<void>> Function(D deps, JobOutcome outcome)? record,
});

/// The handler of an attempt: the definition of the job, the dependencies, and the work, or `null`.
typedef _Running<D> = ({Job<Object?, D> job, D deps, Work<D>? work});

/// One attempt of a job: the work or the unbound dependencies, the run of the handler, and the commit.
final class _JobRun<R, D> {
  _JobRun(this.runner, this.at);

  final JobRunner<R, D> runner;
  final _AttemptContext<D> at;

  /// The notes of the handler.
  final Map<String, Object?> notes = {};

  /// Has the work of the attempt, if the job has the scope `attempt`.
  final List<Work<D>> _begun = [];

  /// Has the work when it commits. Then the work does not roll back.
  final Set<Work<D>> _committing = {};

  /// The definition of the job.
  late final Job<Object?, D> definition;

  /// The dependencies of the handler.
  late final D deps;

  /// The time after which the handler stops.
  late final DateTime deadline;

  /// The effects that the handler records.
  late final Effects recorded = Effects(clock: runner.clock.now);

  /// The context of the handler.
  late final JobContext ctx = _contextOf();

  /// The origin of the effects of the attempt.
  late final EffectOrigin origin = EffectOrigin.job(
    id: at.job.jobId,
    endpoint: at.job.name,
    logger: ctx.logger,
    traceId: at.job.traceId,
    traceparent: at.span.traceparent,
    deadline: deadline,
  );

  Work<D>? get begun => _begun.lastOrNull;

  /// Gives a failed attempt with the [issues] and the [effects].
  JobAttempt failed(Issues issues, {List<RecordedEffect> effects = const []}) =>
      .new(job: at.job, attempt: at.attempt, issues: issues, effects: effects, notes: notes);

  /// Opens the dependencies of the [job], runs it with the [input], and settles the attempt.
  ///
  /// If the work did not commit, it rolls back, also if a step throws.
  Future<JobAttempt> start(Job<Object?, D> job, Object? input) async {
    definition = job;
    deadline = runner.clock.now().add(job.timeout);
    switch (await _open()) {
      case Fail(:final issues):
        return failed(issues);
      case Pass(:final value):
        deps = value;
    }
    try {
      return await _settle(input);
    } on Object catch (error, stackTrace) {
      return failed(Issues.single(Unexpected(error, stackTrace)), effects: recorded.records);
    } finally {
      await _rollback();
    }
  }

  /// Gives the dependencies of the handler: from a new work for the scope `attempt`, else from `unbound`.
  Future<Checked<D>> _open() async {
    try {
      if (definition.scope != .attempt) {
        final make = runner.unbound;
        if (make == null) return Fail(Issues.single(const Required(), at: IssuePath.root / 'unbound'));
        return Pass(make(runner.root));
      }
      final unit = runner.work;
      if (unit == null) return Fail(Issues.single(const Required(), at: IssuePath.root / 'work'));
      final begun = await unit.begin(runner.root, requestId: at.job.jobId, options: _options());
      return begun.map((work) => (_begun..add(work)).last.deps);
    } on Object catch (error, stackTrace) {
      return Fail(Issues.single(Unexpected(error, stackTrace)));
    }
  }

  /// Gives the options of the work of the attempt.
  WorkOptions _options() => WorkOptions(
    scope: .attempt,
    isolation: definition.work.isolation,
    readOnly: definition.work.readOnly ?? false,
    timeout: definition.work.timeout ?? definition.timeout,
  );

  /// Gives the context of the handler.
  JobContext _contextOf() {
    final (job, operation) = (at.job, at.operation);
    return JobContext(
      jobId: job.jobId,
      name: job.name,
      attempt: at.attempt,
      enqueuedAt: job.enqueuedAt,
      scheduledFor: job.scheduledFor,
      deadline: deadline,
      effects: recorded,
      clock: runner.clock,
      trace: at.span,
      onNote: (key, value) => notes[key] = value,
      onProgress: runner._progressOf(job.jobId, operation),
      isCancelled: operation == null ? null : () => operation.cancelled,
      logger: runner.logger.child({'requestId': ?job.requestId, 'traceId': ?job.traceId}),
    );
  }

  /// Runs the handler with the [input], commits the work, and delivers the `afterCommit` effects.
  Future<JobAttempt> _settle(Object? input) async {
    final result = await runner._run((job: definition, deps: deps, work: begun), ctx, input);
    final records = recorded.records;
    switch (result) {
      case Fail(:final issues):
        return failed(issues, effects: records);
      case Pass(value: final outcome):
        if (await _commit(outcome, records) case final issues?) return failed(issues, effects: records);
        await _deliver(records);
        return JobAttempt(job: at.job, attempt: at.attempt, outcome: outcome, effects: records, notes: notes);
    }
  }

  /// Checks the effects, adds the outbox effects, records the [outcome], and commits the work. Gives the issues of
  /// the first step that fails, or `null`.
  Future<Issues?> _commit(JobOutcome outcome, List<RecordedEffect> records) async {
    if (runner._settler.check(.job, records) case final issues?) return issues;
    switch (runner._settler.envelopes(origin, records)) {
      case Fail(:final issues):
        return issues;
      case Pass(value: final envelopes):
        if (await _append(envelopes) case Fail(:final issues)) return issues;
    }
    if (await _record(outcome) case Fail(:final issues)) return issues;
    final begun = this.begun;
    if (begun == null) return null;
    _committing.add(begun);
    return (await begun.commit()).issuesOrNull;
  }

  /// Adds the [envelopes] to the outbox in the work. A job with no work or no outbox cannot add them.
  Future<Checked<void>> _append(List<EffectEnvelope> envelopes) async {
    if (envelopes.isEmpty) return Checked.ok;
    final (begun, store) = (this.begun, runner.outbox);
    if (begun == null || store == null) return Fail(Issues.single(Unexpected(JobRunner._noOutbox(at.job))));
    return Work.runIn(begun, () => store(begun.deps).append(envelopes));
  }

  /// Calls the `record` of the attempt with the [outcome], in the work and before the commit.
  Future<Checked<void>> _record(JobOutcome outcome) async {
    final (record, begun) = (at.record, this.begun);
    if (record == null) return Checked.ok;
    return begun == null ? record(deps, outcome) : Work.runIn(begun, () => record(deps, outcome));
  }

  /// Gives the `afterCommit` effects of the [records] to their handlers, with the unbound dependencies.
  Future<void> _deliver(List<RecordedEffect> records) async {
    final make = runner.unbound;
    if (make == null) return;
    await runner._settler.deliver(
      origin,
      records,
      deps: () => make(runner.root),
      thrown: (error, _) => ctx.logger.error(
        'An effect handler failed after the commit. The engine dropped the effect.',
        fields: {'jobId': at.job.jobId, 'job': at.job.name, 'failure': '$error'},
      ),
    );
  }

  /// Rolls back the work, if it did not commit. The attempt already failed, so an error of the rollback is ignored.
  /// The work closes when its connection closes.
  Future<void> _rollback() async {
    final begun = this.begun;
    if (begun == null || _committing.contains(begun)) return;
    try {
      await begun.rollback();
    } on Object {
      // The attempt already failed.
    }
  }
}

/// One pass of the scheduler over the due slots of one scheduled job.
///
/// The overlap rule of the job also applies between the slots of one pass, for example after a catch-up.
final class _SlotPass<D> {
  _SlotPass(this.store, this.job, {required this.now, required ScheduledRun? last}) {
    // The latest slot can be a cancelled skip, so the store also gives the oldest run that is not finished.
    if (last != null && last.busy) _open.add(last.openSlot ?? last.slot);
  }

  final JobStore store;
  final ScheduledJob<D> job;
  final DateTime now;

  /// The slots of the pass, with their actions.
  final List<ScheduledSlot> slots = [];

  /// Has the slot of the run that is not finished, for the note of a skipped slot. It is empty if no run is open.
  final List<DateTime> _open = [];

  /// Enqueues each of the [due] slots, the oldest first. Gives the slots with their actions.
  Future<Checked<List<ScheduledSlot>>> run(Iterable<DateTime> due) async {
    for (final slot in due) {
      final action = _actionFor();
      slots.add(ScheduledSlot(job.name, slot, action));
      if (action == .deferred) continue;
      if (action == .enqueued && job.overlap != .allow) {
        _open
          ..clear()
          ..add(slot);
      }
      if (await _enqueue(slot, action) case Fail(:final issues)) return Fail(issues);
    }
    return Pass(slots);
  }

  /// Gives the action for the next slot, from the overlap rule of the job.
  ScheduleAction _actionFor() => switch (job.overlap) {
    .skip when _open.isNotEmpty => .skipped,
    .queue when _open.isNotEmpty => .deferred,
    .skip || .queue || .allow => .enqueued,
  };

  /// Enqueues the [slot] with the id `ScheduledJob.slotId`. A skipped slot is then cancelled.
  Future<Checked<void>> _enqueue(DateTime slot, ScheduleAction action) async {
    final queued = QueuedJob(
      jobId: JobId(job.slotId(slot)),
      name: job.name,
      input: ScheduledJob.slotData(slot),
      enqueuedAt: now,
      dueAt: slot,
      queue: job.queue.name,
      scheduledFor: slot,
    );
    if (await store.enqueue(queued) case Fail(:final issues)) return Fail(issues);
    return action == .skipped ? _cancel(queued, slot) : Checked.ok;
  }

  /// Cancels the skipped [queued] job, only while no worker claimed it.
  ///
  /// Another scheduler can enqueue the same slot after the run before it finished, and a worker can then run it.
  /// Then the slot is enqueued.
  Future<Checked<void>> _cancel(QueuedJob queued, DateTime slot) async {
    final note = 'skipped: the run for ${_open.map((open) => open.toIso8601String()).join()} is not finished';
    switch (await store.finish(queued.jobId, state: .cancelled, note: note, attempt: 0)) {
      case Pass():
        return Checked.ok;
      case Fail(:final issues) when issues.any((issue) => issue.kind is Conflict):
        slots.setAll(slots.length - 1, [ScheduledSlot(job.name, slot, .enqueued)]);
        return Checked.ok;
      case Fail(:final issues):
        return Fail(issues);
    }
  }
}
