import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/aws_emulator.dart';

void main() {
  group('DynamoConnectionStore', skip: noEmulator, () {
    useEmulator();
    late DynamoDbClient client;
    late DynamoConnectionStore store;

    setUp(() async {
      client = emulatorDynamo();
      store = DynamoConnectionStore(client: client, table: 'cadence_connections_${Random().nextInt(1 << 30)}');
      expect(await createTable(client, DynamoConnectionStore.tableDefinition(store.table)), isPass());
      expect(await client('UpdateTimeToLive', DynamoConnectionStore.timeToLive(store.table)), isPass());
    });

    tearDown(() async {
      await client('DeleteTable', {'TableName': store.table});
      client.close();
    });

    final openedAt = DateTime.utc(2026, 12, 15, 9, 30);

    test('keeps the identity and the data of a connection', () async {
      final connection = SocketConnection.of(
        const ConnectionId('Lb1=abc'),
        endpoint: 'Chat',
        openedAt: openedAt,
        identity: const Identity(subject: 'ada', issuer: 'test', kind: .user, scopes: {'chat', 'read'}, tenant: 't1'),
        data: {
          'room': 'lobby',
          'count': 2,
        },
      );
      expect(await store.put(connection), isPass());
      final found = (await store.find(const ConnectionId('Lb1=abc'))).valueOrNull!;
      expect((found.id, found.endpoint, found.openedAt), (const ConnectionId('Lb1=abc'), 'Chat', openedAt));
      final identity = found.identity!;
      expect(
        (identity.subject, identity.issuer, identity.kind, identity.tenant),
        ('ada', 'test', CredentialKind.user, 't1'),
      );
      expect(identity.scopes, {'chat', 'read'});
      expect(found.data, {'room': 'lobby', 'count': 2});
    });

    test('an anonymous connection has no identity', () async {
      await store.put(SocketConnection.of(const ConnectionId('c2'), endpoint: 'News', openedAt: openedAt));
      final found = (await store.find(const ConnectionId('c2'))).valueOrNull!;
      expect(found.identity, isNull);
      expect(found.data, isEmpty);
    });

    test('remove deletes the connection, and find then gives null', () async {
      await store.put(SocketConnection.of(const ConnectionId('c3'), endpoint: 'Chat', openedAt: openedAt));
      expect(await store.remove(const ConnectionId('c3')), isPass());
      expect(await store.find(const ConnectionId('c3')), isPass(isNull));
    });

    test('the item expires after the lifetime of a socket', () async {
      await store.put(SocketConnection.of(const ConnectionId('c4'), endpoint: 'Chat', openedAt: openedAt));
      final item = await client('GetItem', {
        'TableName': store.table,
        'Key': {
          'pk': {'S': 'c4'},
        },
      });
      final ttl = int.parse((((item.valueOrNull!['Item']! as Map)['ttl']! as Map)['N']! as String));
      expect(ttl, openedAt.add(DynamoConnectionStore.maxLifetime).millisecondsSinceEpoch ~/ 1000 + 1);
    });
  });
}
