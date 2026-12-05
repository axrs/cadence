part of 'dynamo_outbox_store.dart';

/// One entry of the outbox, as [DynamoOutboxStore.inspect] gives it to an operator.
final class OutboxRecord {
  /// Makes the record.
  const OutboxRecord({
    required this.effectId,
    required this.type,
    required this.endpoint,
    required this.status,
    required this.attempts,
    required this.recordedAt,
    required this.due,
    this.issues = const [],
  });

  /// The id of the effect.
  final String effectId;

  /// The type of the effect, for example `cadence.enqueue_job`.
  final String type;

  /// The endpoint of the request that recorded the effect.
  final String endpoint;

  /// `pending`, `claimed`, `delivered` or `dead`.
  final String status;

  /// The number of attempts to deliver the effect.
  final int attempts;

  /// The time of the record.
  final DateTime recordedAt;

  /// The time of the next attempt.
  final DateTime due;

  /// The codes of the issues of the last failed attempt.
  final List<String> issues;

  /// Gives the record as Data.
  Map<String, Object?> toData() => {
    'effectId': effectId,
    'type': type,
    'endpoint': endpoint,
    'status': status,
    'attempts': attempts,
    'recordedAt': recordedAt.toUtc().toIso8601String(),
    'due': due.toUtc().toIso8601String(),
    'issues': issues,
  };
}
