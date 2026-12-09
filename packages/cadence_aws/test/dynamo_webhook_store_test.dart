import 'dart:math';

import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_test/webhooks.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';
import 'package:test/test.dart';

import 'support/aws_emulator.dart';

/// A [DynamoWebhookStore] on two new tables in the AWS Emulator. [close] deletes the tables.
final class DynamoWebhookStoreUnderTest implements WebhookStoreUnderTest {
  DynamoWebhookStoreUnderTest._(this._client, this._store);

  static Future<DynamoWebhookStoreUnderTest> create() async {
    final client = emulatorDynamo();
    final suffix = Random().nextInt(1 << 30);
    final store = DynamoWebhookStore(
      client: client,
      subscriptionTable: 'cadence_webhook_subscriptions_$suffix',
      attemptTable: 'cadence_webhook_attempts_$suffix',
    );
    expect(await createTable(client, DynamoWebhookStore.subscriptionsDefinition(store.subscriptionTable)), isPass());
    expect(await createTable(client, DynamoWebhookStore.attemptsDefinition(store.attemptTable)), isPass());
    return DynamoWebhookStoreUnderTest._(client, store);
  }

  final DynamoDbClient _client;
  final DynamoWebhookStore _store;

  @override
  // The interface names the getter.
  // ignore: match-getter-setter-field-names
  SubscriptionStore get subscriptions => _store;

  @override
  // The interface names the getter.
  // ignore: match-getter-setter-field-names
  DeliveryStore get deliveries => _store;

  @override
  Future<void> close() async {
    await _client('DeleteTable', {'TableName': _store.subscriptionTable});
    await _client('DeleteTable', {'TableName': _store.attemptTable});
    _client.close();
  }
}

void main() {
  // The function `runWebhookStoreConformance` declares the tests of the group.
  // ignore: avoid-empty-test-groups
  group('DynamoWebhookStore', skip: noEmulator, () {
    useEmulator();
    runWebhookStoreConformance('DynamoWebhookStore', DynamoWebhookStoreUnderTest.create);
  });
}
