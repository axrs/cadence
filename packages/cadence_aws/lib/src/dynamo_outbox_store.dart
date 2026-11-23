/// The outbox store of DynamoDB.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'batched_unit_of_work.dart';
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
    final ids = {for (final envelope in envelopes) envelope.effectId};
    if (ids.length != envelopes.length) return Fail(Issues.single(const Conflict(reason: 'duplicate_effect')));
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
            for (final id in ids) {'pk': _s(id)},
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
        return Fail(Issues.single(const Conflict(reason: 'duplicate_effect')));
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
        'ExpressionAttributeValues': {':open': _s('open')},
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
        final key = _str(item, 'orderingKey');
        // An earlier open entry with the same key holds this entry back.
        if (key != null && !blocked.add(key)) continue;
        final attempts = _int(item, 'attempts');
        final due = switch (_str(item, 'status')) {
          'claimed' => _int(item, 'leaseUntil'),
          _ when attempts == 0 && _bool(item, 'eager') => _int(item, 'recordedAt') + eagerGrace.inMilliseconds,
          _ => _int(item, 'due'),
        };
        if (due > now) continue;
        final updated = await client('UpdateItem', {
          'TableName': table,
          'Key': {'pk': item['pk']},
          'UpdateExpression': 'SET #status = :claimed, attempts = :next, leaseUntil = :until',
          'ConditionExpression': 'attempts = :seen AND attribute_exists(#open)',
          'ExpressionAttributeNames': {'#status': 'status', '#open': 'open'},
          'ExpressionAttributeValues': {
            ':claimed': _s('claimed'),
            ':next': _n(attempts + 1),
            ':seen': _n(attempts),
            ':until': _n(now + lease.inMilliseconds),
          },
        });
        switch (updated) {
          case Pass():
            claimed.add(
              OutboxEntry(
                _envelopeOf(item),
                attempt: attempts + 1,
                issues: StoredIssue.fromJson(_json(item, 'issues')),
              ),
            );
          case Fail(:final issues) when !_conditionFailed(issues):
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
  Future<Checked<void>> delivered(String effectId, {int? attempt}) =>
      _close(effectId, 'SET #status = :status REMOVE #open, leaseUntil', {':status': _s('delivered')}, attempt);

  @override
  Future<Checked<void>> retryLater(String effectId, {required DateTime at, required Issues issues, int? attempt}) =>
      _close(
        effectId,
        'SET #status = :status, due = :due, issues = :issues REMOVE leaseUntil',
        {
          ':status': _s('pending'),
          ':due': _n(at.toUtc().millisecondsSinceEpoch),
          ':issues': _s(jsonEncode(StoredIssue.toJson(issues))),
        },
        attempt,
      );

  @override
  Future<Checked<void>> dead(String effectId, {required Issues issues, int? attempt}) => _close(
    effectId,
    'SET #status = :status, issues = :issues REMOVE #open, leaseUntil',
    {':status': _s('dead'), ':issues': _s(jsonEncode(StoredIssue.toJson(issues)))},
    attempt,
  );

  /// Changes the entry [effectId] with the [update]. If [attempt] is not `null`, the entry must be claimed with that
  /// attempt, else the result is `Fail` with `Conflict`.
  Future<Checked<void>> _close(String effectId, String update, Map<String, Object?> values, int? attempt) async {
    if (batch?.check() case Fail(:final issues)) return Fail(issues);
    final result = await client('UpdateItem', {
      'TableName': table,
      'Key': {'pk': _s(effectId)},
      'UpdateExpression': update,
      'ConditionExpression': attempt == null
          ? 'attribute_exists(pk)'
          : 'attribute_exists(pk) AND #status = :fenceClaimed AND attempts = :fenceAttempt',
      'ExpressionAttributeNames': {'#status': 'status', if (update.contains('#open')) '#open': 'open'},
      'ExpressionAttributeValues': {
        ...values,
        if (attempt != null) ...{':fenceClaimed': _s('claimed'), ':fenceAttempt': _n(attempt)},
      },
    });
    return switch (result) {
      Fail(:final issues) when _conditionFailed(issues) => Fail(
        Issues.single(attempt == null ? NotFound('outbox entry', effectId) : const Conflict(reason: 'claim_lost')),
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
          'ExpressionAttributeValues': {':dead': _s('dead')},
        } else ...{
          'IndexName': 'open',
          'KeyConditionExpression': '#open = :open',
          'ExpressionAttributeNames': {'#open': 'open'},
          'ExpressionAttributeValues': {':open': _s('open')},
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
      status: _str(item, 'status') ?? 'pending',
      attempts: _int(item, 'attempts'),
      recordedAt: envelope.recordedAt,
      due: DateTime.fromMillisecondsSinceEpoch(_int(item, 'due'), isUtc: true),
      issues: [
        for (final issue in (_json(item, 'issues') as List<Object?>?) ?? const [])
          if (issue case {'code': final String code}) code,
      ],
    );
  }

  /// The `Put` of the [envelope]. If the data of the [envelope] is not Data, the result is a `Fail`.
  Checked<Map<String, Object?>> _putOf(EffectEnvelope envelope) => switch (_jsonData(envelope.data)) {
    Fail(:final issues) => Fail(issues),
    Pass(value: final data) => Pass({
      'Put': {'TableName': table, 'Item': _itemOf(envelope, data), 'ConditionExpression': 'attribute_not_exists(pk)'},
    }),
  };

  static Map<String, Object?> _itemOf(EffectEnvelope envelope, Object? data) {
    final recorded = envelope.recordedAt.toUtc().millisecondsSinceEpoch;
    return {
      'pk': _s(envelope.effectId),
      'open': _s('open'),
      // The record time first, with a fixed width, so the index sorts the entries by time.
      'sk': _s('${recorded.toString().padLeft(15, '0')}#${envelope.effectId}'),
      'status': _s('pending'),
      'attempts': _n(0),
      'due': _n(recorded),
      'recordedAt': _n(recorded),
      'eager': {'BOOL': envelope.eager},
      'orderingKey': ?(envelope.orderingKey == null ? null : _s(envelope.orderingKey!)),
      'envelope': _s(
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
    final stored = _json(item, 'envelope')! as Map<String, Object?>;
    return EffectEnvelope(
      effectId: _str(item, 'pk')!,
      type: stored['type']! as String,
      data: stored['data'],
      eager: _bool(item, 'eager'),
      requestId: stored['requestId']! as String,
      endpoint: stored['endpoint']! as String,
      recordedAt: DateTime.fromMillisecondsSinceEpoch(_int(item, 'recordedAt'), isUtc: true),
      orderingKey: _str(item, 'orderingKey'),
      traceId: stored['traceId'] as String?,
      traceparent: stored['traceparent'] as String?,
      subject: stored['subject'] as String?,
      version: stored['version'] as String?,
    );
  }

  static Map<String, Object?> _s(String value) => {'S': value};

  static bool _bool(Map<String, Object?> item, String name) => (item[name] as Map<String, Object?>?)?['BOOL'] == true;

  static Map<String, Object?> _n(int value) => {'N': '$value'};

  static String? _str(Map<String, Object?> item, String name) => (item[name] as Map<String, Object?>?)?['S'] as String?;

  static int _int(Map<String, Object?> item, String name) =>
      int.parse((item[name] as Map<String, Object?>?)?['N'] as String? ?? '0');

  static Object? _json(Map<String, Object?> item, String name) => switch (_str(item, name)) {
    final text? => jsonDecode(text),
    null => null,
  };

  static bool _conditionFailed(Issues issues) => issues.any(
    (issue) => switch (issue.kind) {
      Conflict(reason: 'condition_failed') => true,
      // An issue has many kinds, and an app adds its own. The other kinds share one answer.
      // ignore: avoid-wildcard-cases-with-sealed-classes
      _ => false,
    },
  );

  static Checked<void> _done(Checked<Object?> result) => switch (result) {
    Pass() => .ok,
    Fail(:final issues) => Fail(issues),
  };
}

/// Changes the [data] into plain JSON values, with the JSON codec of the engine.
///
/// If the [data] is not Data, the result is a `Fail`.
Checked<Object?> _jsonData(Object? data) => switch (const JsonCodec().encode(data)) {
  Fail(:final issues) => Fail(issues),
  Pass(:final value) => Pass(jsonDecode(utf8.decode(value.bytes ?? const []))),
};
