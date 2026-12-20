/// A `ConnectionStore` in DynamoDB, for the sockets of an API Gateway WebSocket API.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'dynamo_attributes.dart';
import 'dynamo_db_client.dart';
import 'dynamo_tables.dart';

/// Keeps the open sockets in a DynamoDB table, one item for each `ConnectionId`.
///
/// On AWS Lambda, each event of a socket can run in a different execution environment. Thus the state of a
/// connection must be in a store that each environment can read. Each item has a `ttl` of [lifetime] after the open.
/// Thus DynamoDB removes the item of a socket whose `$disconnect` event did not come.
final class DynamoConnectionStore implements ConnectionStore {
  /// Makes the store with the [client] and the [table].
  DynamoConnectionStore({required this.client, this.table = 'cadence_connections', this.lifetime = maxLifetime});

  /// The time that API Gateway keeps a socket open, at most: two hours.
  static const maxLifetime = Duration(hours: 2);

  /// The DynamoDB client.
  final DynamoDbClient client;

  /// The name of the table.
  final String table;

  /// The time after the open when DynamoDB can remove the item.
  final Duration lifetime;

  /// Gives the input of `CreateTable` for the [table]: the key `pk`.
  static Map<String, Object?> tableDefinition(String table) => pkTableDefinition(table);

  /// Gives the input of `UpdateTimeToLive` for the [table]: the attribute `ttl`.
  static Map<String, Object?> timeToLive(String table) => {
    'TableName': table,
    'TimeToLiveSpecification': {'Enabled': true, 'AttributeName': 'ttl'},
  };

  @override
  Future<Checked<void>> put(SocketConnection connection) async => switch (_itemOf(connection)) {
    Fail(:final issues) => Fail(issues),
    Pass(value: final item) => (await client('PutItem', {'TableName': table, 'Item': item})).map((_) {}),
  };

  @override
  Future<Checked<SocketConnection?>> find(ConnectionId id) async =>
      (await client('GetItem', {'TableName': table, 'Key': _key(id), 'ConsistentRead': true})).map(
        (output) => switch (output['Item']) {
          final Map<String, Object?> item => _connectionOf(item),
          _ => null,
        },
      );

  @override
  Future<Checked<void>> remove(ConnectionId id) async =>
      (await client('DeleteItem', {'TableName': table, 'Key': _key(id)})).map((_) {});

  static Map<String, Object?> _key(String id) => {
    'pk': {'S': id},
  };

  Checked<Map<String, Object?>> _itemOf(SocketConnection connection) => StoredData.toText(connection.data).map(
    (data) => {
      ..._key(connection.id),
      'endpoint': {'S': connection.endpoint},
      'opened_at': millisValue(connection.openedAt),
      'identity': {'S': jsonEncode(_identityOf(connection))},
      'data': {'S': data},
      'ttl': numberValue(connection.openedAt.add(lifetime).millisecondsSinceEpoch ~/ 1000 + 1),
    },
  );

  static Map<String, Object?> _identityOf(SocketConnection connection) => {
    'subject': ?connection.subject,
    'issuer': ?connection.issuer,
    'kind': ?connection.kind?.name,
    'scopes': connection.scopes.toList()..sort(),
    'tenant': ?connection.tenant,
    'authenticated_at': ?connection.authenticatedAt?.millisecondsSinceEpoch,
  };

  static SocketConnection _connectionOf(Map<String, Object?> item) {
    final identity = (jsonDecode(textOf('identity', item) ?? '{}') as Map).cast<String, Object?>();
    return SocketConnection(
      id: ConnectionId(textOf('pk', item) ?? ''),
      endpoint: textOf('endpoint', item) ?? '',
      openedAt: .fromMillisecondsSinceEpoch(intOf('opened_at', item), isUtc: true),
      subject: identity['subject'] as String?,
      issuer: identity['issuer'] as String?,
      kind: _kindOf(identity['kind']),
      scopes: {...(identity['scopes'] as List? ?? const []).cast<String>()},
      tenant: identity['tenant'] as String?,
      authenticatedAt: switch (identity['authenticated_at']) {
        final int millis => .fromMillisecondsSinceEpoch(millis, isUtc: true),
        _ => null,
      },
      data: (jsonDecode(textOf('data', item) ?? '{}') as Map).cast(),
    );
  }

  static CredentialKind? _kindOf(Object? name) {
    for (final kind in CredentialKind.values) {
      if (kind.name == name) return kind;
    }
    return null;
  }

  @override
  String toString() => 'DynamoConnectionStore($table)';
}
