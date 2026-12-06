/// The store of the queued jobs.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../http/request_id.dart';
import 'job_id.dart';

/// A job in the queue, as the job store keeps it.
final class QueuedJob {
  /// Makes the queued job.
  const QueuedJob({
    required this.jobId,
    required this.name,
    required this.input,
    required this.enqueuedAt,
    required this.dueAt,
    this.queue = 'standard',
    this.dedupeKey,
    this.requestId,
    this.traceId,
    this.traceparent,
    this.scheduledFor,
  });

  /// The id of the job. It is the id of the effect that enqueued the job, so it does not change across attempts.
  final JobId jobId;

  /// The name of the job.
  final String name;

  /// The Data of the input, from the contract of the job.
  final Object? input;

  /// The time when a handler recorded the job.
  final DateTime enqueuedAt;

  /// The time from which a worker can run the job.
  final DateTime dueAt;

  /// The name of the queue of the job.
  final String queue;

  /// The key that stops a second job with the same name and key, or `null`.
  final String? dedupeKey;

  /// The id of the request that enqueued the job, or `null`.
  final RequestId? requestId;

  /// The id of the trace of the request that enqueued the job, or `null`.
  final String? traceId;

  /// The W3C `traceparent` of the span that enqueued the job, or `null`. The span of the job links to it.
  final String? traceparent;

  /// The slot of a scheduled job, or `null`.
  final DateTime? scheduledFor;

  @override
  bool operator ==(Object other) =>
      other is QueuedJob &&
      other.jobId == jobId &&
      other.name == name &&
      Data.equals(other.input, input) &&
      other.enqueuedAt == enqueuedAt &&
      other.dueAt == dueAt &&
      other.queue == queue &&
      other.dedupeKey == dedupeKey &&
      other.requestId == requestId &&
      other.traceId == traceId &&
      other.traceparent == traceparent &&
      other.scheduledFor == scheduledFor;

  @override
  int get hashCode => Object.hash(
    jobId,
    name,
    Data.hash(input),
    enqueuedAt,
    dueAt,
    queue,
    dedupeKey,
    requestId,
    traceId,
    traceparent,
    scheduledFor,
  );

  @override
  String toString() => 'QueuedJob($name, $jobId)';
}

/// The state of a job in the store.
enum JobState {
  /// The job waits in the queue until its due time.
  queued,

  /// A worker claimed the job, and runs an attempt.
  claimed,

  /// The job is complete.
  done,

  /// The handler stopped the job. It does not run again, and it is not a dead letter.
  cancelled,

  /// The job failed, and it does not run again until an operator retries it.
  dead,
}

/// A job that a worker claimed, with the number of the attempt.
final class ClaimedJob {
  /// Makes the claimed job.
  const ClaimedJob(this.job, {required this.attempt, this.issues});

  /// The queued job.
  final QueuedJob job;

  /// The number of this attempt. The first claim is 1. A requeue that does not count an attempt keeps the number.
  final int attempt;

  /// The issues of the last failed attempt, or `null`.
  final Issues? issues;

  @override
  String toString() => 'ClaimedJob(${job.name}, ${job.jobId}, attempt $attempt)';
}

/// The latest slot of a scheduled job in the store, and the state of its run.
final class ScheduledRun {
  /// Makes the run.
  const ScheduledRun(this.slot, this.state, {this.openSlot});

  /// The slot, in UTC.
  final DateTime slot;

  /// The state of the run of the slot.
  final JobState state;

  /// The oldest slot of the job whose run is not finished, in UTC, or `null` if each run is finished.
  ///
  /// This slot can be older than [slot]. For example, `Overlap.skip` records a slot as cancelled while the run of
  /// an older slot continues.
  final DateTime? openSlot;

  /// Whether the run is not finished: it is queued or claimed.
  bool get open => state == .queued || state == .claimed;

  /// Whether a run of the job is not finished: this run, or the run of [openSlot].
  bool get busy => open || openSlot != null;

  @override
  bool operator ==(Object other) =>
      other is ScheduledRun && other.slot == slot && other.state == state && other.openSlot == openSlot;

  @override
  int get hashCode => Object.hash(slot, state, openSlot);

  @override
  String toString() => 'ScheduledRun($slot, ${state.name}${openSlot == null ? '' : ', open: $openSlot'})';
}

/// The queue of the jobs of an app.
///
/// The app implements this interface for its database or its queue service. The outbox relay calls [enqueue] for
/// each `EnqueueJob` effect, after the request committed. A worker calls [claim], runs each job, and records the
/// result with [finish], [requeue] or [dead]. The methods do not throw. A failure is a `Fail`.
///
/// The `JobRunner` calls [finish], and [requeue] without issues, in the unit of work of the attempt. Thus the result
/// commits with the data of the job.
abstract interface class JobStore {
  /// The kind of a lost claim: `Conflict` with the reason `claim_lost`.
  ///
  /// The lease ended, and another worker or relay claimed the job or the entry. The stores of jobs and of the outbox
  /// give it.
  static const claimLost = Conflict(reason: 'claim_lost');

  /// Adds [job] to the queue.
  ///
  /// The relay delivers an effect at least one time. Thus, do these checks:
  ///
  /// - If the store has a job with the same `jobId`, give `Pass` and do not add a second job.
  /// - The job can have a `dedupeKey`. If a job with the same name and key waits in the queue, give `Pass`. Do not
  ///   add the job.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<void>> enqueue(QueuedJob job);

  /// Claims a maximum of [limit] jobs of the [queue] that are due now, in the sequence of their due time.
  ///
  /// A job can be claimed if it is queued and due, or if the lease of its last claim ended. The claim holds each job
  /// for [lease], and adds one to its attempts. If the worker stops, another worker can claim the job after the
  /// lease.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<List<ClaimedJob>>> claim({required String queue, required int limit, required Duration lease});

  /// Records that the job [jobId] is `JobState.done` or `JobState.cancelled`, with an optional [note].
  ///
  /// If the store has no job [jobId], gives `Fail` with `NotFound`.
  ///
  /// If [attempt] is not `null`, the store changes the job only if the job is claimed with that attempt. Else it gives
  /// `Fail` with [claimLost]: the lease ended, and another worker claimed the job. A worker gives the attempt of its
  /// claim, so it cannot change a job that it does not hold.
  ///
  /// An [attempt] of 0 changes the job only if the job is queued and has no attempts. A scheduler uses it to cancel a
  /// slot that no worker claimed.
  Future<Checked<void>> finish(JobId jobId, {required JobState state, String? note, int? attempt});

  /// Puts the job [jobId] in the queue again, due [at].
  ///
  /// If [countsAttempt] is `false`, the next claim keeps the number of this attempt: the handler asked for more
  /// time, and the attempt did not fail. The [issues] are the issues of a failed attempt, or `null`. If the store
  /// has no job [jobId], gives `Fail` with `NotFound`.
  ///
  /// If [attempt] is not `null`, the store changes the job only if the job is claimed with that attempt. Else it gives
  /// `Fail` with [claimLost]: the lease ended, and another worker claimed the job. A worker gives the attempt of its
  /// claim, so it cannot change a job that it does not hold.
  Future<Checked<void>> requeue(
    JobId jobId, {
    required DateTime at,
    Issues? issues,
    bool countsAttempt = true,
    int? attempt,
  });

  /// Records that the job [jobId] failed with [issues], and must not run again.
  ///
  /// The job stays in the store with its input and its issues, so an operator can examine it and retry it. If the
  /// store has no job [jobId], gives `Fail` with `NotFound`.
  ///
  /// If [attempt] is not `null`, the store changes the job only if the job is claimed with that attempt. Else it gives
  /// `Fail` with [claimLost]: the lease ended, and another worker claimed the job. A worker gives the attempt of its
  /// claim, so it cannot change a job that it does not hold.
  Future<Checked<void>> dead(JobId jobId, {required Issues issues, int? attempt});

  /// Gives the job with the name [name] that has the latest `scheduledFor`, or `null` if there is no such job.
  ///
  /// The `ScheduledRun.openSlot` is the oldest `scheduledFor` of a job with the name [name] that is queued or
  /// claimed. The scheduler of the `JobRunner` calls this method to find the slots that it must enqueue, and to
  /// apply the overlap rule. If the store gives no `openSlot`, the scheduler sees only the state of the latest slot.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<ScheduledRun?>> lastScheduled(String name);
}
