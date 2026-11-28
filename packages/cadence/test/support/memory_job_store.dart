import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// One job in a [MemoryJobStore].
final class MemoryJob {
  MemoryJob(this.job) : dueAt = job.dueAt;

  final QueuedJob job;
  JobState state = .queued;
  DateTime dueAt;
  DateTime? leaseEnds;
  int attempts = 0;
  Issues? issues;
  String? note;
}

/// A job store in memory for the tests. It applies the rules of `JobStore`, and logs each call.
base class MemoryJobStore implements JobStore {
  MemoryJobStore({DateTime Function()? now}) : _now = now ?? (() => DateTime.utc(2026, 12, 8));

  final DateTime Function() _now;

  /// The jobs, by their id, in the sequence of `enqueue`.
  final Map<String, MemoryJob> jobs = {};

  /// Each call, for example `finish job_1 done`.
  final List<String> log = [];

  /// The queued jobs, in the sequence of `enqueue`.
  List<QueuedJob> get queued => [for (final job in jobs.values) job.job];

  @override
  Future<Checked<void>> enqueue(QueuedJob job) async {
    final duplicate =
        jobs.containsKey(job.jobId) ||
        (job.dedupeKey != null &&
            jobs.values.any(
              (other) => other.state == .queued && other.job.name == job.name && other.job.dedupeKey == job.dedupeKey,
            ));
    if (!duplicate) jobs[job.jobId] = MemoryJob(job);
    log.add('enqueue ${job.jobId}${duplicate ? ' skipped' : ''}');
    return Checked.ok;
  }

  @override
  Future<Checked<List<ClaimedJob>>> claim({required String queue, required int limit, required Duration lease}) async {
    final now = _now();
    final due =
        jobs.values
            .where(
              (job) =>
                  job.job.queue == queue &&
                  ((job.state == .queued && !job.dueAt.isAfter(now)) ||
                      (job.state == .claimed && job.leaseEnds!.isBefore(now))),
            )
            .toList()
          ..sort((a, b) => a.dueAt.compareTo(b.dueAt));
    final claimed = [
      for (final job in due.take(limit))
        ClaimedJob(
          (job
                ..state = .claimed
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
  Future<Checked<void>> finish(String jobId, {required JobState state, String? note, int? attempt}) => _change(
    jobId,
    attempt,
    'finish $jobId ${state.name}',
    (job) => job
      ..state = state
      ..note = note,
  );

  @override
  Future<Checked<void>> requeue(
    String jobId, {
    required DateTime at,
    Issues? issues,
    bool countsAttempt = true,
    int? attempt,
  }) => _change(jobId, attempt, 'requeue $jobId${countsAttempt ? '' : ' free'}', (job) {
    job
      ..state = .queued
      ..dueAt = at
      ..issues = issues ?? job.issues;
    if (!countsAttempt) job.attempts -= 1;
  });

  @override
  Future<Checked<void>> dead(String jobId, {required Issues issues, int? attempt}) => _change(
    jobId,
    attempt,
    'dead $jobId',
    (job) => job
      ..state = .dead
      ..issues = issues,
  );

  @override
  Future<Checked<ScheduledRun?>> lastScheduled(String name) async {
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

  Future<Checked<void>> _change(String jobId, int? attempt, String entry, void Function(MemoryJob job) change) async {
    final job = jobs[jobId];
    if (job == null) return Fail(Issues.single(NotFound('job', id: jobId)));
    if (attempt != null &&
        // A conditional inside `!=` has no context type, so a dot shorthand is not valid here.
        // ignore: prefer-shorthands-with-enums
        (job.state != (attempt == 0 ? JobState.queued : JobState.claimed) || job.attempts != attempt)) {
      return Fail(Issues.single(const Conflict(reason: 'claim_lost')));
    }
    change(job);
    log.add(entry);
    return Checked.ok;
  }
}
