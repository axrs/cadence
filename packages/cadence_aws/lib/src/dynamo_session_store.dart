/// The browser sessions in a DynamoDB table.
library;

import 'dart:convert';
import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'dynamo_attributes.dart';
import 'dynamo_db_client.dart';
import 'dynamo_tables.dart';

/// A [SessionStore] on a DynamoDB table.
///
/// Each method calls DynamoDB at once, not in the work of a request, because the authenticator runs before the work.
/// A rotation is one `TransactWriteItems` call: it deletes the old item and puts the new item. The delete needs the
/// old item with the `touched_at` that the store read, so of two rotations at the same time, only one passes.
///
/// The table has the string key `pk`, the hash of the id. Make it with [tableDefinition]. Then make the TTL of
/// DynamoDB active with [timeToLive], so that DynamoDB deletes each session after its absolute end. Remove the sessions
/// that ended earlier with `purge` in a scheduled job.
final class DynamoSessionStore implements SessionStore {
  /// Makes the store on the [table].
  DynamoSessionStore({required this.client, this.table = 'cadence_sessions'});

  /// The client of DynamoDB.
  final DynamoDbClient client;

  /// The name of the table.
  final String table;

  /// The input of `CreateTable` for a table with the name [table]: the string key `pk`, and payment for each
  /// request.
  static Map<String, Object?> tableDefinition(String table) => pkTableDefinition(table);

  /// The input of `UpdateTimeToLive` for the table [table]: the attribute `ttl` has the absolute end, in seconds.
  static Map<String, Object?> timeToLive(String table) => {
    'TableName': table,
    'TimeToLiveSpecification': {'Enabled': true, 'AttributeName': 'ttl'},
  };

  static final _random = Random();

  @override
  Future<Checked<void>> create(Session session) async {
    final Map<String, Object?> item;
    switch (_itemOf(session)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        item = value;
    }
    return switch (await client('PutItem', {
      'TableName': table,
      'Item': item,
      'ConditionExpression': 'attribute_not_exists(pk)',
    })) {
      Fail(issues: Issues(firstOrNull: Issue(kind: Conflict(reason: 'condition_failed')))) => Fail(
        Issues.single(SessionStore.sessionExists, source: .store),
      ),
      Fail(:final issues) => Fail(issues),
      Pass() => Checked.ok,
    };
  }

  @override
  Future<Checked<Session?>> find(String hash, {required DateTime now}) async =>
      (await _read(hash)).map((session) => session != null && session.isLiveAt(now) ? session : null);

  @override
  Future<Checked<bool>> touch(String hash, {required DateTime now}) async {
    final found = await find(hash, now: now);
    if (found case Fail(:final issues)) return Fail(issues);
    final session = found.valueOrNull;
    if (session == null) return const Pass(false);
    final touched = session.copyWith(touchedAt: now);
    return switch (await client('UpdateItem', {
      'TableName': table,
      'Key': _key(hash),
      'UpdateExpression': 'SET touched_at = :now, idle_expires_at = :end',
      'ConditionExpression': 'idle_expires_at > :now',
      'ExpressionAttributeValues': {':now': millisValue(now), ':end': millisValue(touched.idleExpiresAt)},
    })) {
      Fail(issues: Issues(firstOrNull: Issue(kind: Conflict(reason: 'condition_failed')))) => const Pass(false),
      Fail(:final issues) => Fail(issues),
      Pass() => const Pass(true),
    };
  }

  @override
  Future<Checked<Session?>> rotate(
    String hash,
    String newHash, {
    required DateTime now,
    Map<String, Object?>? data,
  }) async {
    // A concurrent touch or rotation makes the transaction fail. Then read the session again, and try again.
    for (var attempt = 0; attempt < _attempts; attempt++) {
      final found = await find(hash, now: now);
      if (found case Fail(:final issues)) return Fail(issues);
      final old = found.valueOrNull;
      if (old == null) return const Pass(null);
      final moved = old.copyWith(hash: newHash, touchedAt: now, data: data);
      final item = _itemOf(moved);
      if (item case Fail(:final issues)) return Fail(issues);
      switch (await client('TransactWriteItems', _moveTransaction(hash, old, item.valueOrNull!))) {
        case Pass():
          return Pass(moved);
        case Fail(issues: Issues(firstOrNull: Issue(kind: Conflict()))):
          await Future<void>.delayed(Duration(milliseconds: 5 + _random.nextInt(20 * (attempt + 1))));
        case Fail(:final issues):
          return Fail(issues);
      }
    }
    return Fail(Issues.single(UnitOfWork.concurrentUpdate, source: .store));
  }

  /// Gives the transaction that deletes the [old] session of the [hash] and puts the [item] of the new session.
  ///
  /// The delete fails if a touch changed the old session after the read.
  Map<String, Object?> _moveTransaction(String hash, Session old, Map<String, Object?> item) => {
    'TransactItems': [
      {
        'Delete': {
          'TableName': table,
          'Key': _key(hash),
          'ConditionExpression': 'touched_at = :touched',
          'ExpressionAttributeValues': {':touched': millisValue(old.touchedAt)},
        },
      },
      {
        'Put': {'TableName': table, 'Item': item, 'ConditionExpression': 'attribute_not_exists(pk)'},
      },
    ],
  };

  @override
  Future<Checked<void>> delete(String hash) async =>
      (await client('DeleteItem', {'TableName': table, 'Key': _key(hash)})).map((_) {});

  @override
  Future<Checked<int>> purge({required DateTime now}) async {
    var removed = 0;
    Object? start;
    do {
      final scanned = await client('Scan', _expiredScan(now, start));
      if (scanned case Fail(:final issues)) return Fail(issues);
      final page = scanned.valueOrNull!;
      final deleted = await _deleteExpired(now, (page['Items'] as List<Object?>? ?? const []).cast());
      if (deleted case Fail(:final issues)) return Fail(issues);
      removed += deleted.valueOrNull!;
      start = page['LastEvaluatedKey'];
    } while (start != null);
    return Pass(removed);
  }

  /// Gives the input of a `Scan` for the keys of the sessions that are idle at [now], from the key [start].
  Map<String, Object?> _expiredScan(DateTime now, Object? start) => {
    'TableName': table,
    'ConsistentRead': true,
    'ProjectionExpression': 'pk',
    'FilterExpression': 'idle_expires_at <= :now',
    'ExpressionAttributeValues': {':now': millisValue(now)},
    'ExclusiveStartKey': ?start,
  };

  /// Deletes the sessions of the [keys] that are still idle at [now], and gives the number of deleted sessions.
  Future<Checked<int>> _deleteExpired(DateTime now, List<Map<String, Object?>> keys) async {
    var removed = 0;
    for (final key in keys) {
      // The condition keeps a session that a rotation or a touch made live after the scan.
      switch (await client('DeleteItem', {
        'TableName': table,
        'Key': key,
        'ConditionExpression': 'idle_expires_at <= :now',
        'ExpressionAttributeValues': {':now': millisValue(now)},
      })) {
        case Pass():
          removed++;
        case Fail(issues: Issues(firstOrNull: Issue(kind: Conflict()))):
          break;
        case Fail(:final issues):
          return Fail(issues);
      }
    }
    return Pass(removed);
  }

  Future<Checked<Session?>> _read(String hash) async =>
      (await client('GetItem', {'TableName': table, 'Key': _key(hash), 'ConsistentRead': true})).map(
        (output) => switch (output['Item']) {
          final Map<String, Object?> item => _sessionOf(item),
          _ => null,
        },
      );

  static const _attempts = 8;

  static Map<String, Object?> _key(String hash) => {
    'pk': {'S': hash},
  };

  static Checked<Map<String, Object?>> _itemOf(Session session) => switch (StoredData.toText(session.data)) {
    Fail(:final issues) => Fail(issues),
    Pass(value: final data) => Pass({
      'pk': {'S': session.hash},
      'subject': {'S': session.subject},
      'data': {'S': data},
      'created_at': millisValue(session.createdAt),
      'touched_at': millisValue(session.touchedAt),
      'idle_ms': numberValue(session.idle.inMilliseconds),
      'expires_at': millisValue(session.expiresAt),
      'idle_expires_at': millisValue(session.idleExpiresAt),
      'ttl': numberValue(session.expiresAt.millisecondsSinceEpoch ~/ 1000 + 1),
    }),
  };

  static Session _sessionOf(Map<String, Object?> item) {
    String text(String name) => (item[name]! as Map<String, Object?>)['S']! as String;
    int number(String name) => int.parse((item[name]! as Map<String, Object?>)['N']! as String);
    DateTime time(String name) => .fromMillisecondsSinceEpoch(number(name), isUtc: true);
    return Session(
      hash: text('pk'),
      subject: text('subject'),
      data: (jsonDecode(text('data')) as Map).cast(),
      createdAt: time('created_at'),
      touchedAt: time('touched_at'),
      idle: Duration(milliseconds: number('idle_ms')),
      expiresAt: time('expires_at'),
    );
  }

  @override
  String toString() => 'DynamoSessionStore($table)';
}
