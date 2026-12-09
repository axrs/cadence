import 'dart:math';

import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/aws_emulator.dart';

/// A [DynamoSessionStore] on a new table in the AWS Emulator. [close] deletes the table.
final class DynamoSessionStoreUnderTest implements SessionStoreUnderTest {
  DynamoSessionStoreUnderTest._(this._client, this.store);

  static Future<DynamoSessionStoreUnderTest> create() async {
    final client = emulatorDynamo();
    final store = DynamoSessionStore(client: client, table: 'cadence_sessions_${Random().nextInt(1 << 30)}');
    expect(await createTable(client, DynamoSessionStore.tableDefinition(store.table)), isPass());
    expect(await client('UpdateTimeToLive', DynamoSessionStore.timeToLive(store.table)), isPass());
    return DynamoSessionStoreUnderTest._(client, store);
  }

  final DynamoDbClient _client;

  @override
  final DynamoSessionStore store;

  @override
  Future<void> close() async {
    await _client('DeleteTable', {'TableName': store.table});
    _client.close();
  }
}

void main() {
  // The function `runSessionStoreConformance` declares the tests of the group.
  // ignore: avoid-empty-test-groups
  group('DynamoSessionStore', skip: noEmulator, () {
    useEmulator();
    runSessionStoreConformance('DynamoSessionStore', DynamoSessionStoreUnderTest.create);
  });
}
