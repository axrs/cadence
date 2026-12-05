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
    'AttributeDefinitions': _attributes,
    'KeySchema': [
      {'AttributeName': 'pk', 'KeyType': 'HASH'},
    ],
    'GlobalSecondaryIndexes': [_openIndex],
    'BillingMode': 'PAY_PER_REQUEST',
  };

  /// The attributes of the keys of the table and of the index `open`.
  static const _attributes = [
    {'AttributeName': 'pk', 'AttributeType': 'S'},
    {'AttributeName': 'open', 'AttributeType': 'S'},
    {'AttributeName': 'sk', 'AttributeType': 'S'},
  ];

  /// The index `open`: the open entries, sorted by the record time.
  static const _openIndex = {
    'IndexName': 'open',
    'KeySchema': [
      {'AttributeName': 'open', 'KeyType': 'HASH'},
      {'AttributeName': 'sk', 'KeyType': 'RANGE'},
    ],
    'Projection': {'ProjectionType': 'ALL'},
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
    switch (Checked.all(envelopes.map(_putOf))) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: final puts):
        if (await _noneStored(envelopes) case Fail(:final issues)) return Fail(issues);
        return _write(puts);
    }
  }

  /// Gives a `Fail` if the table has the effect id of one of the [envelopes] already.
  ///
  /// The condition of each `Put` also checks the effect id at the commit.
  Future<Checked<void>> _noneStored(List<EffectEnvelope> envelopes) async {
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
    return switch (found) {
      Fail(:final issues) => Fail(issues),
      Pass(:final value) when responsesOf(table, value).isNotEmpty => Fail(Issues.single(OutboxStore.duplicateEffect)),
      Pass() => Checked.ok,
    };
  }

  /// Adds the [puts] to the batch of the work. Outside a request, writes them at once in one transaction.
  Future<Checked<void>> _write(List<Map<String, Object?>> puts) async {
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
    return _ClaimRun(this, now: now, limit: limit, lease: lease, eagerGrace: eagerGrace).all();
  }

  /// Gives the `Query` of a page of the open entries after [start], in the sequence of their record time.
  ///
  /// If [limit] is not `null`, the page has at most [limit] entries.
  Map<String, Object?> _openQuery(Object? start, {int? limit}) => {
    'TableName': table,
    'IndexName': 'open',
    'KeyConditionExpression': '#open = :open',
    'ExpressionAttributeNames': {'#open': 'open'},
    'ExpressionAttributeValues': {':open': textValue('open')},
    'Limit': ?limit,
    'ExclusiveStartKey': ?start,
  };

  /// Gives the `Scan` of a page of the dead entries after [start].
  Map<String, Object?> _deadScan(Object? start) => {
    'TableName': table,
    'FilterExpression': '#status = :dead',
    'ExpressionAttributeNames': {'#status': 'status'},
    'ExpressionAttributeValues': {':dead': textValue('dead')},
    'ExclusiveStartKey': ?start,
  };

  /// Claims the open entry [item] for the [lease] after [now], in milliseconds.
  ///
  /// Gives `null` if a different relay claimed the entry first.
  Future<Checked<OutboxEntry?>> _claimOne(
    Map<String, Object?> item, {
    required int now,
    required Duration lease,
  }) async {
    final attempts = intOf('attempts', item);
    final updated = await client('UpdateItem', _claimUpdate(item, attempts, until: now + lease.inMilliseconds));
    return switch (updated) {
      Pass() => Pass(
        OutboxEntry(_envelopeOf(item), attempt: attempts + 1, issues: StoredIssue.fromJson(_json('issues', item))),
      ),
      Fail(:final issues) when !isConditionFailed(issues) => Fail(issues),
      // A different relay claimed the entry first.
      Fail() => const Pass(null),
    };
  }

  /// Gives the `UpdateItem` that claims the [item] after [attempts] attempts, with a lease [until] a time.
  ///
  /// The update passes only if the entry is open, and no different relay claimed the same attempt.
  Map<String, Object?> _claimUpdate(Map<String, Object?> item, int attempts, {required int until}) => {
    'TableName': table,
    'Key': {'pk': item['pk']},
    'UpdateExpression': 'SET #status = :claimed, attempts = :next, leaseUntil = :until',
    'ConditionExpression': 'attempts = :seen AND attribute_exists(#open)',
    'ExpressionAttributeNames': {'#status': 'status', '#open': 'open'},
    'ExpressionAttributeValues': {
      ':claimed': textValue('claimed'),
      ':next': numberValue(attempts + 1),
      ':seen': numberValue(attempts),
      ':until': numberValue(until),
    },
  };

  /// Gives the time in milliseconds when a relay can claim the open entry [item].
  ///
  /// A claimed entry waits for the end of its lease. A new eager entry waits for the [eagerGrace].
  static int _dueOf(Map<String, Object?> item, Duration eagerGrace) => switch (textOf('status', item)) {
    'claimed' => intOf('leaseUntil', item),
    _ when intOf('attempts', item) == 0 && _bool('eager', item) =>
      intOf('recordedAt', item) + eagerGrace.inMilliseconds,
    _ => intOf('due', item),
  };

  @override
  Future<Checked<void>> delivered(EffectId effectId, {int? attempt}) => _close(
    'SET #status = :status REMOVE #open, leaseUntil',
    {':status': textValue('delivered')},
    effectId,
    attempt: attempt,
  );

  @override
  Future<Checked<void>> retryLater(EffectId effectId, {required DateTime at, required Issues issues, int? attempt}) =>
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
  Future<Checked<void>> dead(EffectId effectId, {required Issues issues, int? attempt}) => _close(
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
      switch (await client(failed ? 'Scan' : 'Query', failed ? _deadScan(start) : _openQuery(start, limit: limit))) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(:final value):
          records.addAll(itemsOf(value).take(limit - records.length).map(_recordOf));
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

  /// The width of the record time in a sort key. A time in milliseconds has at most 15 digits until the year 33658.
  static const _timeWidth = 15;

  static Map<String, Object?> _itemOf(EffectEnvelope envelope, Object? data) {
    final recorded = envelope.recordedAt.toUtc().millisecondsSinceEpoch;
    return {
      'pk': textValue(envelope.effectId),
      'open': textValue('open'),
      // The record time first, with a fixed width, so the index sorts the entries by time.
      'sk': textValue('${recorded.toString().padLeft(_timeWidth, '0')}#${envelope.effectId}'),
      'status': textValue('pending'),
      'attempts': numberValue(0),
      'due': numberValue(recorded),
      'recordedAt': numberValue(recorded),
      'eager': {'BOOL': envelope.eager},
      if (envelope.orderingKey case final key?) 'orderingKey': textValue(key),
      'envelope': textValue(jsonEncode(_envelopeJson(envelope, data))),
    };
  }

  /// Gives the parts of the [envelope] that the item keeps as JSON, with the stored [data].
  static Map<String, Object?> _envelopeJson(EffectEnvelope envelope, Object? data) => {
    'type': envelope.type,
    'data': data,
    'requestId': envelope.requestId,
    'endpoint': envelope.endpoint,
    'traceId': envelope.traceId,
    'traceparent': envelope.traceparent,
    'subject': envelope.subject,
    'version': envelope.version,
  };

  static EffectEnvelope _envelopeOf(Map<String, Object?> item) {
    final stored = _json('envelope', item)! as Map<String, Object?>;
    return EffectEnvelope(
      effectId: EffectId(textOf('pk', item)!),
      type: stored['type']! as String,
      data: stored['data'],
      eager: _bool('eager', item),
      requestId: RequestId(stored['requestId']! as String),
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

/// One claim of the open entries: it reads the pages of the index `open`, and claims each due entry.
final class _ClaimRun {
  _ClaimRun(this._store, {required this.now, required this.limit, required this.lease, required this.eagerGrace});

  final DynamoOutboxStore _store;

  /// The time of the claim in milliseconds.
  final int now;

  /// The maximum number of entries to claim.
  final int limit;

  /// The lease of each claimed entry.
  final Duration lease;

  /// The time that a new eager entry waits before the first claim.
  final Duration eagerGrace;

  /// The ordering keys of the open entries that the run read.
  final blocked = <String>{};

  /// The entries that the run claimed.
  final claimed = <OutboxEntry>[];

  /// Reads each page of the open entries until the run has [limit] entries, and gives the claimed entries.
  Future<Checked<List<OutboxEntry>>> all() async {
    Object? start;
    do {
      final Map<String, Object?> value;
      switch (await _store.client('Query', _store._openQuery(start))) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(value: final read):
          value = read;
      }
      if (await _claimEach(itemsOf(value)) case Fail(:final issues)) return Fail(issues);
      start = value['LastEvaluatedKey'];
    } while (start != null && claimed.length < limit);
    return Pass(claimed);
  }

  /// Whether an earlier open entry has the ordering [key]. Then the entry with the key waits.
  bool _heldBack(String? key) => key != null && blocked.contains(key);

  /// Claims each due entry of the [items] that no earlier open entry holds back, until the run has [limit] entries.
  Future<Checked<void>> _claimEach(Iterable<Map<String, Object?>> items) async {
    for (final item in items) {
      if (claimed.length >= limit) return Checked.ok;
      final key = textOf('orderingKey', item);
      // An earlier open entry with the same key holds this entry back.
      if (_heldBack(key)) continue;
      if (key != null) blocked.add(key);
      if (DynamoOutboxStore._dueOf(item, eagerGrace) > now) continue;
      switch (await _store._claimOne(item, now: now, lease: lease)) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(:final value?):
          claimed.add(value);
        case Pass():
      }
    }
    return Checked.ok;
  }
}
