/// The browser sessions in a DynamoDB table.
library;

import 'dart:convert';
import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'dynamo_db_client.dart';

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
  static Map<String, Object?> tableDefinition(String table) => {
    'TableName': table,
    'AttributeDefinitions': [
      {'AttributeName': 'pk', 'AttributeType': 'S'},
    ],
    'KeySchema': [
      {'AttributeName': 'pk', 'KeyType': 'HASH'},
    ],
    'BillingMode': 'PAY_PER_REQUEST',
  };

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
      Fail(issues: Issues(first: Issue(kind: Conflict(reason: 'condition_failed')))) => Fail(
        Issues.single(const Conflict(reason: 'session_exists'), source: .store),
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
    final Session session;
    switch (await find(hash, now: now)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: null):
        return const Pass(false);
      case Pass(value: final found?):
        session = found;
    }
    final touched = session.copyWith(touchedAt: now);
    return switch (await client('UpdateItem', {
      'TableName': table,
      'Key': _key(hash),
      'UpdateExpression': 'SET touched_at = :now, idle_expires_at = :end',
      'ConditionExpression': 'idle_expires_at > :now',
      'ExpressionAttributeValues': {':now': _n(now), ':end': _n(touched.idleExpiresAt)},
    })) {
      Fail(issues: Issues(first: Issue(kind: Conflict(reason: 'condition_failed')))) => const Pass(false),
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
      final Session old;
      switch (await find(hash, now: now)) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(value: null):
          return const Pass(null);
        case Pass(value: final found?):
          old = found;
      }
      final moved = old.copyWith(hash: newHash, touchedAt: now, data: data);
      final Map<String, Object?> item;
      switch (_itemOf(moved)) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(:final value):
          item = value;
      }
      final written = await client('TransactWriteItems', {
        'TransactItems': [
          {
            'Delete': {
              'TableName': table,
              'Key': _key(hash),
              'ConditionExpression': 'touched_at = :touched',
              'ExpressionAttributeValues': {':touched': _n(old.touchedAt)},
            },
          },
          {
            'Put': {'TableName': table, 'Item': item, 'ConditionExpression': 'attribute_not_exists(pk)'},
          },
        ],
      });
      switch (written) {
        case Pass():
          return Pass(moved);
        case Fail(issues: Issues(first: Issue(kind: Conflict()))):
          await Future<void>.delayed(Duration(milliseconds: 5 + _random.nextInt(20 * (attempt + 1))));
        case Fail(:final issues):
          return Fail(issues);
      }
    }
    return Fail(Issues.single(const Conflict(reason: 'concurrent_update'), source: .store));
  }

  @override
  Future<Checked<void>> delete(String hash) async =>
      (await client('DeleteItem', {'TableName': table, 'Key': _key(hash)})).map((_) {});

  @override
  Future<Checked<int>> purge({required DateTime now}) async {
    var removed = 0;
    Object? start;
    do {
      final Map<String, Object?> page;
      switch (await client('Scan', {
        'TableName': table,
        'ConsistentRead': true,
        'ProjectionExpression': 'pk',
        'FilterExpression': 'idle_expires_at <= :now',
        'ExpressionAttributeValues': {':now': _n(now)},
        'ExclusiveStartKey': ?start,
      })) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(:final value):
          page = value;
      }
      for (final key in (page['Items'] as List<Object?>? ?? const []).cast<Map<String, Object?>>()) {
        // The condition keeps a session that a rotation or a touch made live after the scan.
        switch (await client('DeleteItem', {
          'TableName': table,
          'Key': key,
          'ConditionExpression': 'idle_expires_at <= :now',
          'ExpressionAttributeValues': {':now': _n(now)},
        })) {
          case Pass():
            removed++;
          case Fail(issues: Issues(first: Issue(kind: Conflict()))):
            break;
          case Fail(:final issues):
            return Fail(issues);
        }
      }
      start = page['LastEvaluatedKey'];
    } while (start != null);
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

  static Map<String, Object?> _n(Object value) => {
    'N': '${value is DateTime ? value.millisecondsSinceEpoch : value}',
  };

  static Checked<Map<String, Object?>> _itemOf(Session session) => switch (const JsonCodec().encode(session.data)) {
    Fail(:final issues) => Fail(issues),
    Pass(:final value) => Pass({
      'pk': {'S': session.hash},
      'subject': {'S': session.subject},
      'data': {'S': utf8.decode(value.bytes ?? const [])},
      'created_at': _n(session.createdAt),
      'touched_at': _n(session.touchedAt),
      'idle_ms': _n(session.idle.inMilliseconds),
      'expires_at': _n(session.expiresAt),
      'idle_expires_at': _n(session.idleExpiresAt),
      'ttl': _n(session.expiresAt.millisecondsSinceEpoch ~/ 1000 + 1),
    }),
  };

  static Session _sessionOf(Map<String, Object?> item) {
    String text(String name) => (item[name]! as Map<String, Object?>)['S']! as String;
    int number(String name) => int.parse((item[name]! as Map<String, Object?>)['N']! as String);
    DateTime time(String name) => DateTime.fromMillisecondsSinceEpoch(number(name), isUtc: true);
    return Session(
      hash: text('pk'),
      subject: text('subject'),
      data: (jsonDecode(text('data')) as Map).cast<String, Object?>(),
      createdAt: time('created_at'),
      touchedAt: time('touched_at'),
      idle: Duration(milliseconds: number('idle_ms')),
      expiresAt: time('expires_at'),
    );
  }

  @override
  String toString() => 'DynamoSessionStore($table)';
}
