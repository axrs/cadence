part of 'job_runner.dart';

/// The steps of [JobRunner] that run a body in a unit of work, and record the decision for a claimed job.
extension _WorkSteps<R, D> on JobRunner<R, D> {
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
}

/// Gives the result of a [claimed] job for a runner with no job store.
JobResult _noStore(ClaimedJob claimed) {
  final issues = Issues.single(const Required(), at: IssuePath.root / 'store');
  final attempt = JobAttempt(job: claimed.job, attempt: claimed.attempt, issues: issues);
  return JobResult(attempt, JobDecision(.dead, issues: issues), recorded: Fail(issues));
}

/// Records the [decision] for the job and the attempt of the [claimed] job. If another worker claimed the job
/// after the lease ended, the store gives `Fail`, and the work of the attempt rolls back.
Future<Checked<void>> _record(JobStore store, ClaimedJob claimed, JobDecision decision) {
  final (jobId, attempt) = (claimed.job.jobId, claimed.attempt);
  return switch (decision.next) {
    .done => store.finish(jobId, state: .done, note: decision.note, attempt: attempt),
    .cancelled => store.finish(jobId, state: .cancelled, note: decision.note, attempt: attempt),
    .requeued => store.requeue(jobId, at: decision.at!, countsAttempt: false, attempt: attempt),
    .retried => store.requeue(jobId, at: decision.at!, issues: decision.issues, attempt: attempt),
    .dead => store.dead(jobId, issues: decision.issues!, attempt: attempt),
  };
}

/// Runs [body] in the work [begun]. If [body] throws, gives `Fail` with `Unexpected`.
Future<Checked<T>> _runIn<T, D>(Work<D> begun, Future<Checked<T>> Function(D deps) body) async {
  try {
    return await Work.runIn(begun, () => body(begun.deps));
  } on Object catch (error, stackTrace) {
    return Fail(Issues.single(Unexpected(error, stackTrace)));
  }
}
