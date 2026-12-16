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
  JobState state = .queued;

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
  bool get open => state == .queued || state == .claimed;

  @override
  String toString() => 'FakeJob(${job.name}, ${job.jobId}, ${state.name})';
}

/// A `JobStore` in memory. It applies the rules of `JobStore`, and logs each call.
///
/// ```dart
/// final store = FakeJobStore(now: clock.now);
/// App.build(jobs: Jobs(registry: …, store: (_) => store), …);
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
      if (job.state == .queued) job.job,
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
                  (other.state == .queued || other.state == .claimed) &&
                  other.job.name == job.name &&
                  other.job.dedupeKey == job.dedupeKey,
            ));
    if (!duplicate) jobs[job.jobId] = FakeJob._(job);
    log.add('enqueue ${job.jobId}${duplicate ? ' skipped' : ''}');
    return Checked.ok;
  }

  @override
  Future<Checked<List<ClaimedJob>>> claim({required String queue, required int limit, required Duration lease}) async {
    if (_failure() case final failure?) return failure;
    final now = _now();
    final due = jobs.values.where((job) => _isDue(job, queue, now)).toList()
      ..sort((a, b) => a.dueAt.compareTo(b.dueAt));
    final claimed = [for (final job in due.take(limit)) _claim(job, now, lease)];
    log.add('claim ${claimed.length}');
    return Pass(claimed);
  }

  /// `true` if the [job] of the [queue] can start at [now]: it is queued and due, or its lease ended.
  static bool _isDue(FakeJob job, String queue, DateTime now) =>
      job.job.queue == queue &&
      ((job.state == .queued && !job.dueAt.isAfter(now)) || (job.state == .claimed && job.leaseEnds!.isBefore(now)));

  /// Claims the [job] at [now] for the [lease], and gives the claimed job with its attempt.
  static ClaimedJob _claim(FakeJob job, DateTime now, Duration lease) {
    job
      ..state = .claimed
      ..leaseEnds = now.add(lease)
      ..attempts += 1;
    return ClaimedJob(job.job, attempt: job.attempts, issues: job.issues);
  }

  @override
  Future<Checked<void>> finish(JobId jobId, {required JobState state, String? note, int? attempt}) => _change(
    jobId,
    attempt: attempt,
    entry: 'finish $jobId ${state.name}',
    (job) => job
      ..state = state
      ..note = note,
  );

  @override
  Future<Checked<void>> requeue(
    JobId jobId, {
    required DateTime at,
    Issues? issues,
    bool countsAttempt = true,
    int? attempt,
  }) => _change(jobId, attempt: attempt, entry: 'requeue $jobId${countsAttempt ? '' : ' free'}', (job) {
    job
      ..state = .queued
      ..dueAt = at
      ..issues = issues ?? job.issues;
    if (!countsAttempt) job.attempts -= 1;
  });

  @override
  Future<Checked<void>> dead(JobId jobId, {required Issues issues, int? attempt}) => _change(
    jobId,
    attempt: attempt,
    entry: 'dead $jobId',
    (job) => job
      ..state = .dead
      ..issues = issues,
  );

  @override
  Future<Checked<ScheduledRun?>> lastScheduled(String name) async {
    if (_failure() case final failure?) return failure;
    (DateTime, JobState)? last;
    DateTime? openSlot;
    for (final job in jobs.values) {
      final slot = job.job.scheduledFor;
      if (job.job.name != name || slot == null) continue;
      if (last == null || slot.isAfter(last.$1)) last = (slot, job.state);
      final open = job.state == .queued || job.state == .claimed;
      if (open && (openSlot == null || slot.isBefore(openSlot))) openSlot = slot;
    }
    return Pass(switch (last) {
      (final slot, final state) => ScheduledRun(slot, state, openSlot: openSlot),
      null => null,
    });
  }

  Future<Checked<void>> _change(
    String jobId,
    void Function(FakeJob job) change, {
    required int? attempt,
    required String entry,
  }) async {
    if (_failure() case final failure?) return failure;
    final job = jobs[jobId];
    if (job == null) return Fail(Issues.single(NotFound('job', id: jobId)));
    if (attempt != null &&
        // A conditional inside `!=` has no context type, so a dot shorthand is not valid here.
        // ignore: prefer-shorthands-with-enums
        (job.state != (attempt == 0 ? JobState.queued : JobState.claimed) || job.attempts != attempt)) {
      return Fail(Issues.single(JobStore.claimLost));
    }
    change(job);
    log.add(entry);
    return Checked.ok;
  }

  Fail<Never>? _failure() => _failures.isEmpty ? null : .new(_failures.removeAt(0));

  @override
  String toString() => 'FakeJobStore(${jobs.length} jobs)';
}
