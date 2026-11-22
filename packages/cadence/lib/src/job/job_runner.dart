/// Runs one attempt of a job in its own unit of work.
library;

import 'dart:async';

import 'package:cadence_contract/cadence_contract.dart';

import '../app/app.dart';
import '../effect/effect_registry.dart';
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
    OperationStore Function(D dependencies)? operations,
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
    int maxEffects = defaultMaxEffects,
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
    maxEffects: maxEffects,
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
  static const defaultMaxEffects = 1000;

  /// The root of the app. Each work begins from it.
  final R root;

  /// The jobs of the app.
  final JobRegistry<D> jobs;

  /// The effect routes of the app.
  final EffectRegistry<D> effects;

  /// The unit of work of the app, or `null`.
  final UnitOfWork<R, D>? work;

  /// Gives the outbox store from the dependencies of a work, or `null`.
  final OutboxStore Function(D dependencies)? outbox;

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

  /// Gives the job store from the dependencies of a work, or `null`.
  final JobStore Function(D dependencies)? store;

  /// How long a claim holds a job.
  final Duration lease;

  /// Gives the store of the long-running operations from the dependencies of a work, or `null`.
  ///
  /// If the store has an operation with the id of a job, the runner writes its state: `running` at the start of an
  /// attempt, the progress of the job, and the final state in the work that records the result of the job.
  final OperationStore Function(D dependencies)? operationsBuilder;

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
    final List<ClaimedJob> claimed;
    switch (await _inWork(
      'job_worker',
      (store) => store.claim(queue: queue.name, limit: limit, lease: lease),
    )) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        claimed = value;
    }
    final results = <JobResult>[];
    for (final (index, job) in claimed.indexed) {
      // After the end of the lease, another worker can claim the job. Thus a job must end before the lease ends, or
      // it can run two times at once. The first job starts at the claim, and the lease is longer than its timeout.
      final timeout = jobs.named(job.job.name)?.timeout ?? .zero;
      if (index > 0 && clock.now().add(timeout).isAfter(leaseEnds)) break;
      if (!clock.now().isBefore(leaseEnds)) break;
      results.add(await run(job));
    }
    return Pass(JobReport(results));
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
        final recent = now.subtract(grace);
        final slots = <ScheduledSlot>[];
        for (final job in jobs.jobs.whereType<ScheduledJob<D>>()) {
          final ScheduledRun? last;
          switch (await store.lastScheduled(job.name)) {
            case Fail(:final issues):
              return Fail(issues);
            case Pass(:final value):
              last = value;
          }
          final since = last?.slot ?? recent;
          final due = switch (job.catchUp) {
            // The grace time limits the slots of `none`.
            .none => job.schedule.slots(since.isAfter(recent) ? since : recent, now, limit: job.maxCatchUp),
            .latestOnly => job.schedule.slots(since, now, limit: 1),
            .all => job.schedule.slots(since, now, limit: job.maxCatchUp),
          }.reversed;
          // The latest slot can be a cancelled skip, so the store also gives the oldest run that is not finished.
          var busy = last?.busy ?? false;
          // The slot of the run that is not finished, for the note of a skipped slot.
          var open = busy ? (last!.openSlot ?? last.slot) : null;
          for (final slot in due) {
            final action = switch (job.overlap) {
              .skip when busy => ScheduleAction.skipped,
              .queue when busy => ScheduleAction.deferred,
              .skip || .queue || .allow => ScheduleAction.enqueued,
            };
            slots.add(ScheduledSlot(job.name, slot, action));
            if (action == .deferred) continue;
            // The overlap rule also applies between the slots of one pass, for example after a catch-up.
            if (action == .enqueued && job.overlap != .allow) {
              busy = true;
              open = slot;
            }
            final queued = QueuedJob(
              jobId: job.slotId(slot),
              name: job.name,
              input: ScheduledJob.slotData(slot),
              enqueuedAt: now,
              dueAt: slot,
              queue: job.queue.name,
              scheduledFor: slot,
            );
            if (await store.enqueue(queued) case Fail(:final issues)) return Fail(issues);
            if (action == .skipped) {
              final note = 'skipped: the run for ${open!.toIso8601String()} is not finished';
              // Cancel the slot only while no worker claimed it. Another scheduler can enqueue the same slot after
              // the run before it finished, and a worker can then run it.
              switch (await store.finish(queued.jobId, state: .cancelled, note: note, attempt: 0)) {
                case Pass():
                  break;
                case Fail(:final issues) when issues.any((issue) => issue.kind is Conflict):
                  slots.last = ScheduledSlot(job.name, slot, .enqueued);
                case Fail(:final issues):
                  return Fail(issues);
              }
            }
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
    final job = claimed.job;
    final make = store;
    if (make == null) {
      final issues = Issues.single(const Required(), at: IssuePath.root / 'store');
      final attempt = JobAttempt(job: job, attempt: claimed.attempt, issues: issues);
      return JobResult(attempt, JobDecision(.dead, issues: issues), recorded: Fail(issues));
    }
    final operation = await _startOperation(job.jobId);
    if (operation != null && operation.status.state.finished) {
      // The caller cancelled the operation before the job ran. Then the job does not run.
      const reason = 'the operation is cancelled';
      const decision = JobDecision(.cancelled, note: reason);
      final recorded = await _inWork(job.jobId, (jobStore) => _record(jobStore, job.jobId, claimed.attempt, decision));
      final skipped = JobAttempt(
        job: job,
        attempt: claimed.attempt,
        outcome: const JobOutcome.cancelled(reason: reason),
      );
      return JobResult(skipped, decision, recorded: recorded);
    }
    final attempt = await _attempt(
      job,
      claimed.attempt,
      (dependencies, outcome) async {
        final decision = decide(JobAttempt(job: job, attempt: claimed.attempt, outcome: outcome));
        final recorded = await _record(make(dependencies), job.jobId, claimed.attempt, decision);
        if (recorded is Fail<void>) return recorded;
        return _finishOperation(dependencies, operation, decision, outcome);
      },
      operation: operation,
    );
    // Wait for the last write of the progress, so the result is final when the method ends.
    await operation?.writing;
    final decision = decide(attempt);
    if (attempt.passed) return JobResult(attempt, decision, recorded: .ok);
    final recorded = await _inWorkWith(job.jobId, (dependencies) async {
      final stored = await _record(make(dependencies), job.jobId, claimed.attempt, decision);
      if (stored is Fail<void>) return stored;
      return _finishOperation(dependencies, operation, decision, null);
    });
    return JobResult(attempt, decision, recorded: recorded);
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
          operation.next = status;
          operation.writing ??= _writeProgress(jobId, operation);
        };

  /// Writes the last progress of the [operation] in a new work, until no progress waits.
  ///
  /// If the store keeps a finished state, for example a cancel of the caller, the operation is `cancelled` for the
  /// handler, and the runner writes no more progress. A failure of the store does not stop the job.
  Future<void> _writeProgress(String jobId, _Operation operation) async {
    for (var next = operation.next; next != null; next = operation.next) {
      operation.next = null;
      final status = next;
      final written = await _inWorkWith(jobId, (dependencies) => operationsBuilder!(dependencies).update(status));
      if (written case Fail(:final issues)) {
        if (_finishedIn(issues)) {
          operation.cancelled = true;
          operation.next = null;
        } else {
          logger.log(.warn, 'The runner did not write the progress of an operation.', {
            'jobId': jobId,
            'issues': logger.redaction.codes(issues),
          });
        }
      }
    }
    operation.writing = null;
  }

  /// Whether the [issues] say that the stored operation is finished.
  static bool _finishedIn(Issues issues) =>
      issues.any((issue) => issue.kind == const Conflict(reason: 'operation_finished'));

  /// If the job [jobId] runs an operation that is not finished, writes the state `running`, and gives the operation.
  /// If the operation is finished, for example cancelled, gives it with no change. If the job runs no operation,
  /// gives `null`. A failure of the store does not stop the job, so it gives `null`.
  Future<_Operation?> _startOperation(String jobId) async {
    final make = operationsBuilder;
    if (make == null) return null;
    final found = await _inWorkWith(jobId, (dependencies) async {
      final operationStore = make(dependencies);
      switch (await operationStore.find(jobId)) {
        case Fail(:final issues):
          return Fail<OperationStatus?>(issues);
        case Pass(value: null):
          return const Pass<OperationStatus?>(null);
        case Pass(value: final stored?):
          if (stored.status.state.finished) return Pass<OperationStatus?>(stored.status);
          final running = stored.status.to(.running, clock.now());
          return (await operationStore.update(running)).map((_) => running);
      }
    });
    if (found case Pass(value: final status?)) return _Operation(status);
    return null;
  }

  /// Writes the final state of the [operation] after the [decision], in the work of [dependencies].
  ///
  /// A job that runs again keeps the state `running`. A dead letter gives `failed` with the problem of its issues.
  /// If the caller cancelled the operation while the job ran, the operation stays `cancelled`.
  Future<Checked<void>> _finishOperation(
    D dependencies,
    _Operation? operation,
    JobDecision decision,
    JobOutcome? outcome,
  ) async {
    if (operation == null) return Checked.ok;
    final now = clock.now();
    final status = operation.status;
    final next = switch (decision.next) {
      .done => status.to(.succeeded, now, fraction: 1, resultAt: outcome is JobDone ? outcome.location : null),
      .cancelled => status.to(.cancelled, now, note: decision.note),
      .dead => status.to(.failed, now, failure: Problem.toData(decision.issues!)),
      .requeued || .retried => null,
    };
    if (next == null) return Checked.ok;
    // The store keeps a finished state, for example a cancel of the caller. Then the state does not change.
    final updated = await operationsBuilder!(dependencies).update(next);
    if (updated case Fail(:final issues) when _finishedIn(issues)) return Checked.ok;
    if (updated is Pass) operation.status = next;
    return updated;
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
      Unexpected() ||
      Conflict(reason: 'concurrent_update') => true,
      // An issue has many kinds, and an app adds its own. The other kinds share one answer.
      // ignore: avoid-wildcard-cases-with-sealed-classes
      _ => false,
    },
  );

  /// Records the [decision] for the job [jobId] of the claim with the [attempt]. If another worker claimed the job
  /// after the lease ended, the store gives `Fail`, and the work of the attempt rolls back.
  static Future<Checked<void>> _record(JobStore store, String jobId, int attempt, JobDecision decision) =>
      switch (decision.next) {
        .done => store.finish(jobId, state: .done, note: decision.note, attempt: attempt),
        .cancelled => store.finish(jobId, state: .cancelled, note: decision.note, attempt: attempt),
        .requeued => store.requeue(jobId, at: decision.at!, countsAttempt: false, attempt: attempt),
        .retried => store.requeue(jobId, at: decision.at!, issues: decision.issues, attempt: attempt),
        .dead => store.dead(jobId, issues: decision.issues!, attempt: attempt),
      };

  /// Runs [body] with the job store, in a new work if the app has one. Commits after `Pass`, and rolls back after
  /// `Fail`. This method does not throw.
  Future<Checked<T>> _inWork<T>(String id, Future<Checked<T>> Function(JobStore store) body) {
    final make = store;
    if (make == null) return Future.value(Fail(Issues.single(const Required(), at: IssuePath.root / 'store')));
    return _inWorkWith(id, (dependencies) => body(make(dependencies)));
  }

  /// Runs [body] with the dependencies of a new work if the app has one, else with the unbound dependencies.
  /// Commits after `Pass`, and rolls back after `Fail`. This method does not throw.
  Future<Checked<T>> _inWorkWith<T>(String id, Future<Checked<T>> Function(D dependencies) body) async {
    try {
      final unit = work;
      if (unit == null) {
        final dependencies = unbound;
        if (dependencies == null) return Fail(Issues.single(const Required(), at: IssuePath.root / 'unbound'));
        return await body(dependencies(root));
      }
      final Work<D> begun;
      switch (await unit.begin(root, requestId: id)) {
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

  /// Runs the attempt [attempt] of [job], and records nothing in the job store. This method does not throw.
  ///
  /// A queue that is not a job store uses this method, for example SQS on Lambda. If the job runs a long-running
  /// operation, the runner writes its states as [run] does. The final state comes from [decide], in a new work
  /// after the attempt. If the caller cancelled the operation before the attempt, the job does not run, and the
  /// outcome is `cancelled`.
  Future<JobAttempt> attempt(QueuedJob job, {int attempt = 1}) async {
    final operation = await _startOperation(job.jobId);
    if (operation != null && operation.status.state.finished) {
      return JobAttempt(
        job: job,
        attempt: attempt,
        outcome: const JobOutcome.cancelled(reason: 'the operation is cancelled'),
      );
    }
    final result = await _attempt(job, attempt, null, operation: operation);
    if (operation == null) return result;
    await operation.writing;
    final finished = await _inWorkWith(
      job.jobId,
      (dependencies) => _finishOperation(dependencies, operation, decide(result), result.outcome),
    );
    if (finished case Fail(:final issues)) {
      logger.log(.error, 'The runner did not write the state of an operation.', {
        'jobId': job.jobId,
        'issues': logger.redaction.codes(issues),
      });
    }
    return result;
  }

  /// Runs one attempt. If [record] is not `null`, the runner calls it after a passed handler, in the work of the
  /// attempt and before the commit.
  Future<JobAttempt> _attempt(
    QueuedJob job,
    int attempt,
    Future<Checked<void>> Function(D dependencies, JobOutcome outcome)? record, {
    _Operation? operation,
  }) async {
    final span = SpanContext.of(null);
    final started = clock.now();
    final result = await _attemptIn(job, attempt, record, span, operation);
    final link = SpanContext.parse(job.traceparent);
    try {
      spans.record(
        Span(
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
            'cadence.attempt': attempt,
            'cadence.queue': job.queue,
            'cadence.request_id': ?job.requestId,
            if (result.issues case final issues?) 'cadence.issue_codes': logger.redaction.codes(issues),
          },
          links: [if (link != null) SpanLink(link.traceId, link.spanId)],
        ),
      );
    } on Object {
      // Drop the span. A span must not stop the job.
    }
    return result;
  }

  /// Runs one attempt in the span [span]. The effects of the attempt link to [span].
  Future<JobAttempt> _attemptIn(
    QueuedJob job,
    int attempt,
    Future<Checked<void>> Function(D dependencies, JobOutcome outcome)? record,
    SpanContext span,
    _Operation? operation,
  ) async {
    final notes = <String, Object?>{};
    JobAttempt failed(Issues issues, [List<RecordedEffect> effects = const []]) =>
        .new(job: job, attempt: attempt, issues: issues, effects: effects, notes: notes);

    final definition = jobs.named(job.name);
    if (definition == null) {
      final names = [for (final job in jobs.jobs) job.name];
      return failed(Issues.of(Issue(NotOneOf(names), at: IssuePath.root / 'job', received: Recorded(job.name))));
    }
    final Object? input;
    switch (definition.incoming.parse(job.input)) {
      case Fail(:final issues):
        return failed(
          Issues.of(Issue(ContractViolation(definition.incoming.name, direction: .effect), causes: issues)),
        );
      case Pass(:final value):
        input = value;
    }

    final started = clock.now();
    final deadline = started.add(definition.timeout);
    final scoped = definition.scope == .attempt;
    Work<D>? begun;
    final D dependencies;
    try {
      if (scoped) {
        final unit = work;
        if (unit == null) return failed(Issues.single(const Required(), at: IssuePath.root / 'work'));
        final options = WorkOptions(
          scope: .attempt,
          isolation: definition.work.isolation,
          readOnly: definition.work.readOnly ?? false,
          timeout: definition.work.timeout ?? definition.timeout,
        );
        switch (await unit.begin(root, requestId: job.jobId, options: options)) {
          case Fail(:final issues):
            return failed(issues);
          case Pass(:final value):
            begun = value;
            dependencies = value.dependencies;
        }
      } else {
        final make = unbound;
        if (make == null) return failed(Issues.single(const Required(), at: IssuePath.root / 'unbound'));
        dependencies = make(root);
      }
    } on Object catch (error, stackTrace) {
      return failed(Issues.single(Unexpected(error, stackTrace)));
    }

    final recorded = Effects(clock: clock.now);
    final ctx = JobContext(
      jobId: job.jobId,
      name: job.name,
      attempt: attempt,
      enqueuedAt: job.enqueuedAt,
      scheduledFor: job.scheduledFor,
      deadline: deadline,
      effects: recorded,
      clock: clock,
      trace: span,
      onNote: (key, value) => notes[key] = value,
      onProgress: _progressOf(job.jobId, operation),
      isCancelled: operation == null ? null : () => operation.cancelled,
      logger: logger.child({'requestId': ?job.requestId, 'traceId': ?job.traceId}),
    );
    var committed = false;
    try {
      final result = await _run(definition, dependencies, input, ctx, begun, definition.timeout);
      final records = recorded.records;
      final JobOutcome outcome;
      switch (result) {
        case Fail(:final issues):
          return failed(issues, records);
        case Pass(:final value):
          outcome = value;
      }
      if (_check(records) case final issues?) return failed(issues, records);
      final envelopes = <EffectEnvelope>[];
      final violations = <Issue>[];
      for (final record in records) {
        final route = effects.routeFor(record.effect)!;
        if (route.delivery != .outbox) continue;
        switch (route.encode(record.effect)) {
          case Fail(:final issues):
            violations.addAll(issues);
          case Pass(value: final data):
            envelopes.add(
              EffectEnvelope(
                effectId: record.effectId,
                type: route.name,
                data: data,
                eager: route.eager,
                orderingKey: route.orderingKeyOf(record.effect),
                requestId: job.jobId,
                traceId: job.traceId,
                traceparent: span.traceparent,
                endpoint: job.name,
                recordedAt: record.recordedAt,
              ),
            );
        }
      }
      if (Issues.tryOf(violations) case final found?) return failed(found, records);
      if (envelopes.isNotEmpty) {
        final store = outbox;
        if (begun == null || store == null) {
          return failed(
            Issues.single(
              Unexpected(
                StateError(
                  'The job ${job.name} has no unit of work or outbox, so it cannot add an outbox '
                  'effect. Give it the scope attempt.',
                ),
              ),
            ),
            records,
          );
        }
        final work = begun;
        if (await Work.runIn(work, () => store(work.dependencies).append(envelopes)) case Fail(:final issues)) {
          return failed(issues, records);
        }
      }
      if (record != null) {
        final work = begun;
        final recorded = work == null
            ? await record(dependencies, outcome)
            : await Work.runIn(work, () => record(dependencies, outcome));
        if (recorded case Fail(:final issues)) return failed(issues, records);
      }
      if (begun != null) {
        committed = true;
        if (await begun.commit() case Fail(:final issues)) return failed(issues, records);
      }
      await _deliver(records, ctx, span);
      return JobAttempt(job: job, attempt: attempt, outcome: outcome, effects: records, notes: notes);
    } on Object catch (error, stackTrace) {
      return failed(Issues.single(Unexpected(error, stackTrace)), recorded.records);
    } finally {
      if (begun != null && !committed) {
        try {
          await begun.rollback();
        } on Object {
          // The attempt already failed. The work closes when its connection closes.
        }
      }
    }
  }

  /// Runs the handler in the zone of the work, before [timeout]. A throw becomes `Unexpected`, and a timeout
  /// becomes `DeadlineExceeded`.
  Future<Checked<JobOutcome>> _run(
    Job<Object?, D> job,
    D dependencies,
    Object? input,
    JobContext ctx,
    Work<D>? work,
    Duration timeout,
  ) async {
    Future<Checked<JobOutcome>> body() => .sync(() => job.create(dependencies).run(input, ctx));
    try {
      final running = work == null ? body() : Work.runIn(work, body);
      return await running.timeout(timeout, onTimeout: () => Fail(Issues.single(const DeadlineExceeded())));
    } on Object catch (error, stackTrace) {
      return Fail(Issues.single(Unexpected(error, stackTrace)));
    }
  }

  /// Gives the issues of the [records] that the runner cannot keep, or `null`: too many effects, or an effect that
  /// has no route.
  Issues? _check(List<RecordedEffect> records) {
    if (records.length > maxEffects) {
      return Issues.single(
        TooLarge(Bound(measure: .items, limit: maxEffects)),
        at: IssuePath.root / 'effects',
        hint: Because('the attempt recorded ${records.length} effects. Enqueue the work in more jobs'),
      );
    }
    final types = {
      for (final record in records)
        if (effects.routeFor(record.effect) == null) record.effect.runtimeType,
    };
    if (types.isEmpty) return null;
    final issues = [for (final type in types) Issue(UnregisteredEffect(type))];
    return Issues.tryOf(issues);
  }

  /// Gives each `afterCommit` effect in [records] to its handler, with the dependencies outside the work. This is
  /// best effort: a failure drops the effect, and the logger of the attempt writes an `error` record. The request
  /// side writes the same record.
  Future<void> _deliver(List<RecordedEffect> records, JobContext job, SpanContext span) async {
    final make = unbound;
    if (make == null) return;
    for (final record in records) {
      final route = effects.routeFor(record.effect)!;
      if (route.delivery != .afterCommit) continue;
      Object failure;
      try {
        final result = await route.handle(
          record.effect,
          EffectContext(
            effectId: record.effectId,
            type: route.name,
            requestId: job.jobId,
            traceparent: span.traceparent,
            recordedAt: record.recordedAt,
            deadline: job.deadline,
            logger: job.logger,
          ),
          make(root),
        );
        if (result case Fail(:final issues)) {
          failure = logger.redaction.codes(issues);
        } else {
          continue;
        }
      } on Object catch (error) {
        failure = '$error';
      }
      job.logger.log(.error, 'An effect handler failed after the commit. The runner dropped the effect.', {
        'jobId': job.jobId,
        'job': job.name,
        'effectId': record.effectId,
        'type': route.name,
        'failure': failure,
      });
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

/// The result of one claimed job: the attempt, the decision, and the result of the record in the store.
final class JobResult {
  /// Makes the result.
  const JobResult(this.attempt, this.decision, {required this.recorded});

  /// The attempt.
  final JobAttempt attempt;

  /// The decision after the attempt.
  final JobDecision decision;

  /// The result of the record of the decision in the job store.
  ///
  /// If it is a `Fail`, the store did not change. The job runs again after the lease of its claim.
  final Checked<void> recorded;

  @override
  String toString() => 'JobResult(${attempt.job.name}, ${decision.next.name})';
}

/// The results of one [JobRunner.runOnce].
final class JobReport {
  /// Makes the report.
  JobReport(List<JobResult> results) : results = List.unmodifiable(results);

  /// The result of each claimed job, in the sequence of the claim.
  final List<JobResult> results;

  /// The number of claimed jobs.
  int get claimed => results.length;

  /// The results with the decision [next].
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

  /// The progress that waits for its write, or `null`.
  OperationStatus? next;

  /// The write of the progress that runs, or `null`.
  Future<void>? writing;

  /// Whether the runner found that the caller cancelled the operation.
  bool cancelled = false;

  @override
  String toString() => '_Operation($status)';
}
