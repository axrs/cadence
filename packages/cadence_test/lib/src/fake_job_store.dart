/// A job store in memory for tests.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// One job in a [FakeJobStore].
final class FakeJob {
  FakeJob._(this.job) : dueAt = job.dueAt;

  /// The job as the store got it.
  final QueuedJob job;

  /// The state of the job.
  JobState state = JobState.queued;

  /// The time from which a worker can claim the job.
  DateTime dueAt;

  /// The end of the lease of the last claim, or `null`.
  DateTime? leaseEnds;

  /// The number of claims.
  int attempts = 0;

  /// The issues of the last failed attempt, or `null`.
  Issues? issues;

  /// The note of `done` or `cancelled`, or `null`.
  String? note;

  /// Whether the job is not finished: it is queued or claimed.
  bool get open => state == JobState.queued || state == JobState.claimed;

  @override
  String toString() => 'FakeJob(${job.name}, ${job.jobId}, ${state.name})';
}

/// A `JobStore` in memory. It applies the rules of `JobStore`, and logs each call.
///
/// ```dart
/// final store = FakeJobStore(now: clock.now);
/// App.build(jobs: …, jobStore: (_) => store, …);
/// ```
///
/// The store has no transaction. A rollback of a work does not undo a call. Use [failNext] to make a call fail.
final class FakeJobStore implements JobStore {
  /// Makes the store. The [now] function gives the time for the due jobs. The default is the system clock.
  FakeJobStore({DateTime Function()? now}) : _now = now ?? (() => DateTime.now().toUtc());

  final DateTime Function() _now;
  final List<Issues> _failures = [];

  /// The jobs, by their id, in the sequence of `enqueue`.
  final Map<String, FakeJob> jobs = {};

  /// Each call, for example `enqueue job_1`, `claim 2` or `finish job_1 done`.
  final List<String> log = [];

  /// The jobs that wait in the queue, in the sequence of `enqueue`.
  List<QueuedJob> get queued => [
    for (final job in jobs.values)
      if (job.state == JobState.queued) job.job,
  ];

  /// The jobs that are not finished.
  List<FakeJob> get open => [
    for (final job in jobs.values)
      if (job.open) job,
  ];

  /// The jobs in the [state].
  List<FakeJob> withState(JobState state) => [
    for (final job in jobs.values)
      if (job.state == state) job,
  ];

  /// Makes the next call fail with the [issues]. The call does not change the store.
  ///
  /// Each call to this method adds one failure. The calls use the failures in sequence.
  void failNext(Issues issues) => _failures.add(issues);

  @override
  Future<Checked<void>> enqueue(QueuedJob job) async {
    if (_failure() case final failure?) return failure;
    final duplicate =
        jobs.containsKey(job.jobId) ||
        (job.dedupeKey != null &&
            jobs.values.any(
              (other) =>
                  other.state == JobState.queued && other.job.name == job.name && other.job.dedupeKey == job.dedupeKey,
            ));
    if (!duplicate) jobs[job.jobId] = FakeJob._(job);
    log.add('enqueue ${job.jobId}${duplicate ? ' skipped' : ''}');
    return Checked.ok;
  }

  @override
  Future<Checked<List<ClaimedJob>>> claim({required String queue, required int limit, required Duration lease}) async {
    if (_failure() case final failure?) return failure;
    final now = _now();
    final due =
        jobs.values
            .where(
              (job) =>
                  job.job.queue == queue &&
                  ((job.state == JobState.queued && !job.dueAt.isAfter(now)) ||
                      (job.state == JobState.claimed && job.leaseEnds!.isBefore(now))),
            )
            .toList()
          ..sort((a, b) => a.dueAt.compareTo(b.dueAt));
    final claimed = [
      for (final job in due.take(limit))
        ClaimedJob(
          (job
                ..state = JobState.claimed
                ..leaseEnds = now.add(lease)
                ..attempts += 1)
              .job,
          attempt: job.attempts,
          issues: job.issues,
        ),
    ];
    log.add('claim ${claimed.length}');
    return Pass(claimed);
  }

  @override
  Future<Checked<void>> finish(String jobId, {required JobState state, String? note}) => _change(
    jobId,
    'finish $jobId ${state.name}',
    (job) => job
      ..state = state
      ..note = note,
  );

  @override
  Future<Checked<void>> requeue(String jobId, {required DateTime at, Issues? issues, bool countsAttempt = true}) =>
      _change(jobId, 'requeue $jobId${countsAttempt ? '' : ' free'}', (job) {
        job
          ..state = JobState.queued
          ..dueAt = at
          ..issues = issues ?? job.issues;
        if (!countsAttempt) job.attempts -= 1;
      });

  @override
  Future<Checked<void>> dead(String jobId, {required Issues issues}) => _change(
    jobId,
    'dead $jobId',
    (job) => job
      ..state = JobState.dead
      ..issues = issues,
  );

  @override
  Future<Checked<ScheduledRun?>> lastScheduled(String name) async {
    if (_failure() case final failure?) return failure;
    ScheduledRun? last;
    for (final job in jobs.values) {
      final slot = job.job.scheduledFor;
      if (job.job.name == name && slot != null && (last == null || slot.isAfter(last.slot))) {
        last = ScheduledRun(slot, job.state);
      }
    }
    return Pass(last);
  }

  Future<Checked<void>> _change(String jobId, String entry, void Function(FakeJob job) change) async {
    if (_failure() case final failure?) return failure;
    final job = jobs[jobId];
    if (job == null) return Fail(Issues.single(NotFound('job', jobId)));
    change(job);
    log.add(entry);
    return Checked.ok;
  }

  Fail<Never>? _failure() => _failures.isEmpty ? null : Fail(_failures.removeAt(0));

  @override
  String toString() => 'FakeJobStore(${jobs.length} jobs)';
}
