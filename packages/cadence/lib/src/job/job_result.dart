part of 'job_runner.dart';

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
