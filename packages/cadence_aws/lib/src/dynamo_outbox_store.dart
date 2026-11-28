/// The outbox store of DynamoDB.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'batched_unit_of_work.dart';
import 'dynamo_attributes.dart';
import 'dynamo_db_client.dart';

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

/// Keeps the outbox of an app in a DynamoDB table.
///
/// - [append] adds a conditional `Put` for each envelope to the batch of the work. The effects thus commit with
///   the data of the request.
/// - [claim] reads the open entries from the index `open`, in the sequence of their record time. It claims each
///   entry with a conditional `UpdateItem`. Thus two relays never claim the same attempt of an entry.
/// - [delivered], [retryLater] and [dead] change the entry at once.
///
/// An open entry (pending or claimed) has the attribute `open`, and a delivered or dead entry does not. Thus the
/// index holds only the open entries. All open entries share one partition of the index, so a claim reads them in
/// sequence. Make the table and the index with [tableDefinition].
final class DynamoOutboxStore implements OutboxStore {
  /// Makes the store. Give the [batch] of the work in a request. A relay outside a request gives no batch.
  DynamoOutboxStore({required this.client, required this.table, this.batch, Clock clock = const Clock.system()})
    : _clock = clock;

  /// The input of `CreateTable` for a table with the name [table], with the index `open`.
  static Map<String, Object?> tableDefinition(String table) => {
    'TableName': table,
    'AttributeDefinitions': [
      {'AttributeName': 'pk', 'AttributeType': 'S'},
      {'AttributeName': 'open', 'AttributeType': 'S'},
      {'AttributeName': 'sk', 'AttributeType': 'S'},
    ],
    'KeySchema': [
      {'AttributeName': 'pk', 'KeyType': 'HASH'},
    ],
    'GlobalSecondaryIndexes': [
      {
        'IndexName': 'open',
        'KeySchema': [
          {'AttributeName': 'open', 'KeyType': 'HASH'},
          {'AttributeName': 'sk', 'KeyType': 'RANGE'},
        ],
        'Projection': {'ProjectionType': 'ALL'},
      },
    ],
    'BillingMode': 'PAY_PER_REQUEST',
  };

  /// The client of the root.
  final DynamoDbClient client;

  /// The name of the table.
  final String table;

  /// The batch of the work, or `null` outside a request.
  final TransactWrite? batch;

  final Clock _clock;

  @override
  Future<Checked<void>> append(List<EffectEnvelope> envelopes) async {
    if (batch?.check() case Fail(:final issues)) return Fail(issues);
    if (OutboxStore.hasDuplicateIds(envelopes)) return Fail(Issues.single(OutboxStore.duplicateEffect));
    if (envelopes.isEmpty) return Checked.ok;
    final List<Map<String, Object?>> puts;
    switch (Checked.all(envelopes.map(_putOf))) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        puts = value;
    }
    // Look for an effect id that is already there. The condition of each `Put` also checks it at the commit.
    final found = await client('BatchGetItem', {
      'RequestItems': {
        table: {
          'Keys': [
            for (final envelope in envelopes) {'pk': textValue(envelope.effectId)},
          ],
          'ProjectionExpression': 'pk',
          'ConsistentRead': true,
        },
      },
    });
    switch (found) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value)
          when ((value['Responses'] as Map<String, Object?>?)?[table] as List?)?.isNotEmpty ?? false:
        return Fail(Issues.single(OutboxStore.duplicateEffect));
      case Pass():
    }
    if (batch case final batch?) {
      for (final put in puts) {
        if (batch.add(put) case Fail(:final issues)) return Fail(issues);
      }
      return Checked.ok;
    }
    return _done(await client('TransactWriteItems', {'TransactItems': puts}));
  }

  @override
  Future<Checked<List<OutboxEntry>>> claim({
    required int limit,
    required Duration lease,
    required Duration eagerGrace,
  }) async {
    if (batch?.check() case Fail(:final issues)) return Fail(issues);
    final now = _clock.now().toUtc().millisecondsSinceEpoch;
    final blocked = <String>{};
    final claimed = <OutboxEntry>[];
    Object? start;
    do {
      final page = await client('Query', {
        'TableName': table,
        'IndexName': 'open',
        'KeyConditionExpression': '#open = :open',
        'ExpressionAttributeNames': {'#open': 'open'},
        'ExpressionAttributeValues': {':open': textValue('open')},
        'ExclusiveStartKey': ?start,
      });
      final Map<String, Object?> value;
      switch (page) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(value: final read):
          value = read;
      }
      for (final item in (value['Items']! as List<Object?>).cast<Map<String, Object?>>()) {
        if (claimed.length >= limit) return Pass(claimed);
        final key = textOf('orderingKey', item);
        // An earlier open entry with the same key holds this entry back.
        if (key != null && !blocked.add(key)) continue;
        final attempts = intOf('attempts', item);
        final due = switch (textOf('status', item)) {
          'claimed' => intOf('leaseUntil', item),
          _ when attempts == 0 && _bool('eager', item) => intOf('recordedAt', item) + eagerGrace.inMilliseconds,
          _ => intOf('due', item),
        };
        if (due > now) continue;
        final updated = await client('UpdateItem', {
          'TableName': table,
          'Key': {'pk': item['pk']},
          'UpdateExpression': 'SET #status = :claimed, attempts = :next, leaseUntil = :until',
          'ConditionExpression': 'attempts = :seen AND attribute_exists(#open)',
          'ExpressionAttributeNames': {'#status': 'status', '#open': 'open'},
          'ExpressionAttributeValues': {
            ':claimed': textValue('claimed'),
            ':next': numberValue(attempts + 1),
            ':seen': numberValue(attempts),
            ':until': numberValue(now + lease.inMilliseconds),
          },
        });
        switch (updated) {
          case Pass():
            claimed.add(
              OutboxEntry(
                _envelopeOf(item),
                attempt: attempts + 1,
                issues: StoredIssue.fromJson(_json('issues', item)),
              ),
            );
          case Fail(:final issues) when !isConditionFailed(issues):
            return Fail(issues);
          // Another relay claimed the entry first.
          case Fail():
        }
      }
      start = value['LastEvaluatedKey'];
    } while (start != null && claimed.length < limit);
    return Pass(claimed);
  }

  @override
  Future<Checked<void>> delivered(String effectId, {int? attempt}) => _close(
    'SET #status = :status REMOVE #open, leaseUntil',
    {':status': textValue('delivered')},
    effectId,
    attempt: attempt,
  );

  @override
  Future<Checked<void>> retryLater(String effectId, {required DateTime at, required Issues issues, int? attempt}) =>
      _close(
        'SET #status = :status, due = :due, issues = :issues REMOVE leaseUntil',
        {
          ':status': textValue('pending'),
          ':due': numberValue(at.toUtc().millisecondsSinceEpoch),
          ':issues': textValue(jsonEncode(StoredIssue.toJson(issues))),
        },
        effectId,
        attempt: attempt,
      );

  @override
  Future<Checked<void>> dead(String effectId, {required Issues issues, int? attempt}) => _close(
    'SET #status = :status, issues = :issues REMOVE #open, leaseUntil',
    {':status': textValue('dead'), ':issues': textValue(jsonEncode(StoredIssue.toJson(issues)))},
    effectId,
    attempt: attempt,
  );

  /// Changes the entry [effectId] with the [update]. If [attempt] is not `null`, the entry must be claimed with that
  /// attempt, else the result is `Fail` with `Conflict`.
  Future<Checked<void>> _close(String update, Map<String, Object?> values, String effectId, {int? attempt}) async {
    if (batch?.check() case Fail(:final issues)) return Fail(issues);
    final result = await client('UpdateItem', {
      'TableName': table,
      'Key': {'pk': textValue(effectId)},
      'UpdateExpression': update,
      'ConditionExpression': attempt == null
          ? 'attribute_exists(pk)'
          : 'attribute_exists(pk) AND #status = :fenceClaimed AND attempts = :fenceAttempt',
      'ExpressionAttributeNames': {'#status': 'status', if (update.contains('#open')) '#open': 'open'},
      'ExpressionAttributeValues': {
        ...values,
        if (attempt != null) ...{':fenceClaimed': textValue('claimed'), ':fenceAttempt': numberValue(attempt)},
      },
    });
    return switch (result) {
      Fail(:final issues) when isConditionFailed(issues) => Fail(
        Issues.single(attempt == null ? NotFound('outbox entry', id: effectId) : OutboxStore.claimLost),
      ),
      Pass() || Fail() => _done(result),
    };
  }

  /// Reads at most [limit] entries for an operator, for example for `cadence outbox`.
  ///
  /// - If [failed] is `false`, gives the open entries (pending or claimed), oldest first, from the index `open`.
  /// - If [failed] is `true`, gives the dead entries. The table has no index of them, so this reads the full table.
  ///
  /// This method only reads. It is not a part of `OutboxStore`, and a relay does not use it.
  Future<Checked<List<OutboxRecord>>> inspect({bool failed = false, int limit = 50}) async {
    final records = <OutboxRecord>[];
    Object? start;
    do {
      final page = await client(failed ? 'Scan' : 'Query', {
        'TableName': table,
        if (failed) ...{
          'FilterExpression': '#status = :dead',
          'ExpressionAttributeNames': {'#status': 'status'},
          'ExpressionAttributeValues': {':dead': textValue('dead')},
        } else ...{
          'IndexName': 'open',
          'KeyConditionExpression': '#open = :open',
          'ExpressionAttributeNames': {'#open': 'open'},
          'ExpressionAttributeValues': {':open': textValue('open')},
          'Limit': limit,
        },
        'ExclusiveStartKey': ?start,
      });
      switch (page) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(:final value):
          for (final item in (value['Items']! as List<Object?>).cast<Map<String, Object?>>()) {
            if (records.length >= limit) return Pass(records);
            records.add(_recordOf(item));
          }
          start = value['LastEvaluatedKey'];
      }
    } while (start != null && records.length < limit);
    return Pass(records);
  }

  static OutboxRecord _recordOf(Map<String, Object?> item) {
    final envelope = _envelopeOf(item);
    return OutboxRecord(
      effectId: envelope.effectId,
      type: envelope.type,
      endpoint: envelope.endpoint,
      status: textOf('status', item) ?? 'pending',
      attempts: intOf('attempts', item),
      recordedAt: envelope.recordedAt,
      due: DateTime.fromMillisecondsSinceEpoch(intOf('due', item), isUtc: true),
      issues: [
        for (final issue in (_json('issues', item) as List<Object?>?) ?? const [])
          if (issue case {'code': final String code}) code,
      ],
    );
  }

  /// The `Put` of the [envelope]. If the data of the [envelope] is not Data, the result is a `Fail`.
  Checked<Map<String, Object?>> _putOf(EffectEnvelope envelope) => switch (StoredData.toJson(envelope.data)) {
    Fail(:final issues) => Fail(issues),
    Pass(value: final data) => Pass({
      'Put': {'TableName': table, 'Item': _itemOf(envelope, data), 'ConditionExpression': 'attribute_not_exists(pk)'},
    }),
  };

  static Map<String, Object?> _itemOf(EffectEnvelope envelope, Object? data) {
    final recorded = envelope.recordedAt.toUtc().millisecondsSinceEpoch;
    return {
      'pk': textValue(envelope.effectId),
      'open': textValue('open'),
      // The record time first, with a fixed width, so the index sorts the entries by time.
      'sk': textValue('${recorded.toString().padLeft(15, '0')}#${envelope.effectId}'),
      'status': textValue('pending'),
      'attempts': numberValue(0),
      'due': numberValue(recorded),
      'recordedAt': numberValue(recorded),
      'eager': {'BOOL': envelope.eager},
      'orderingKey': ?(envelope.orderingKey == null ? null : textValue(envelope.orderingKey!)),
      'envelope': textValue(
        jsonEncode({
          'type': envelope.type,
          'data': data,
          'requestId': envelope.requestId,
          'endpoint': envelope.endpoint,
          'traceId': envelope.traceId,
          'traceparent': envelope.traceparent,
          'subject': envelope.subject,
          'version': envelope.version,
        }),
      ),
    };
  }

  static EffectEnvelope _envelopeOf(Map<String, Object?> item) {
    final stored = _json('envelope', item)! as Map<String, Object?>;
    return EffectEnvelope(
      effectId: textOf('pk', item)!,
      type: stored['type']! as String,
      data: stored['data'],
      eager: _bool('eager', item),
      requestId: stored['requestId']! as String,
      endpoint: stored['endpoint']! as String,
      recordedAt: DateTime.fromMillisecondsSinceEpoch(intOf('recordedAt', item), isUtc: true),
      orderingKey: textOf('orderingKey', item),
      traceId: stored['traceId'] as String?,
      traceparent: stored['traceparent'] as String?,
      subject: stored['subject'] as String?,
      version: stored['version'] as String?,
    );
  }

  static bool _bool(String name, Map<String, Object?> item) => (item[name] as Map<String, Object?>?)?['BOOL'] == true;

  static Object? _json(String name, Map<String, Object?> item) => switch (textOf(name, item)) {
    final text? => jsonDecode(text),
    null => null,
  };

  static Checked<void> _done(Checked<Object?> result) => switch (result) {
    Pass() => .ok,
    Fail(:final issues) => Fail(issues),
  };
}
