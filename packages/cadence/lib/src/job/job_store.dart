/// The store of the queued jobs.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// A job in the queue, as the job store keeps it.
final class QueuedJob {
  /// Makes the queued job.
  const QueuedJob({
    required this.jobId,
    required this.name,
    required this.input,
    required this.enqueuedAt,
    required this.dueAt,
    this.dedupeKey,
    this.requestId,
    this.traceId,
  });

  /// The id of the job. It is the id of the effect that enqueued the job, so it does not change across attempts.
  final String jobId;

  /// The name of the job.
  final String name;

  /// The Data of the input, from the contract of the job.
  final Object? input;

  /// The time when a handler recorded the job.
  final DateTime enqueuedAt;

  /// The time from which a worker can run the job.
  final DateTime dueAt;

  /// The key that stops a second job with the same name and key, or `null`.
  final String? dedupeKey;

  /// The id of the request that enqueued the job, or `null`.
  final String? requestId;

  /// The id of the trace of the request that enqueued the job, or `null`.
  final String? traceId;

  @override
  bool operator ==(Object other) =>
      other is QueuedJob &&
      other.jobId == jobId &&
      other.name == name &&
      Data.equals(other.input, input) &&
      other.enqueuedAt == enqueuedAt &&
      other.dueAt == dueAt &&
      other.dedupeKey == dedupeKey &&
      other.requestId == requestId &&
      other.traceId == traceId;

  @override
  int get hashCode => Object.hash(jobId, name, Data.hash(input), enqueuedAt, dueAt, dedupeKey, requestId, traceId);

  @override
  String toString() => 'QueuedJob($name, $jobId)';
}

/// The queue of the jobs of an app.
///
/// The app implements this interface for its database or its queue service. The outbox relay calls [enqueue] for
/// each `EnqueueJob` effect, after the request committed. The methods do not throw. A failure is a `Fail`.
abstract interface class JobStore {
  /// Adds [job] to the queue.
  ///
  /// The relay delivers an effect at least one time. Thus, do these checks:
  ///
  /// - If the store has a job with the same `jobId`, give `Pass` and do not add a second job.
  /// - If the job has a `dedupeKey`, and a job with the same name and key waits in the queue, give `Pass` and do
  ///   not add the job.
  Future<Checked<void>> enqueue(QueuedJob job);
}
