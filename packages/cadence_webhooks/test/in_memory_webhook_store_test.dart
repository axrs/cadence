import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/webhooks.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';
import 'package:test/test.dart';

final t0 = DateTime.utc(2026, 12, 13);

WebhookAttempt attempt(int subscription, int minute) => WebhookAttempt(
  subscriptionId: SubscriptionId('sub_$subscription'),
  messageId: MessageId('msg_${subscription}_$minute'),
  eventType: 'product.changed',
  attempt: minute,
  at: t0.add(Duration(minutes: minute)),
  outcome: .failed,
);

WebhookSubscription subscription(int id) => WebhookSubscription(
  id: SubscriptionId('sub_$id'),
  url: Uri.parse('https://example.com/hooks/$id'),
  secrets: const ['whsec_c2VjcmV0'],
  eventTypes: const {'product.changed'},
);

Future<List<int>> minutesOf(InMemoryWebhookStore store, int subscription, {int limit = 50}) async => [
  for (final a in (await store.attempts(SubscriptionId('sub_$subscription'), limit: limit)).valueOrNull!) a.attempt,
];

void main() {
  runWebhookStoreConformance('InMemoryWebhookStore', () async => InMemoryWebhookStoreUnderTest());

  late InMemoryWebhookStore store;
  setUp(() => store = InMemoryWebhookStore());

  test('the attempts of many subscriptions, in any sequence, come back newest first for each subscription', () async {
    // Record the minutes of 20 subscriptions out of sequence: 7, 2, 9, 4, 1, 6, 3, 8, 5.
    for (final minute in [7, 2, 9, 4, 1, 6, 3, 8, 5]) {
      for (var id = 0; id < 20; id++) {
        await store.record(attempt(id, minute));
      }
    }
    for (var id = 0; id < 20; id++) {
      expect(await minutesOf(store, id), [9, 8, 7, 6, 5, 4, 3, 2, 1]);
    }
    expect(await minutesOf(store, 3, limit: 2), [9, 8]);
    expect(await minutesOf(store, 20), isEmpty);
  });

  test('purge removes the old attempts of each subscription, and keeps the sequence of the others', () async {
    for (var id = 0; id < 5; id++) {
      for (final minute in [3, 1, 4, 2]) {
        await store.record(attempt(id, minute));
      }
    }
    expect((await store.purge(before: t0.add(const Duration(minutes: 3)))).valueOrNull, 10);
    for (var id = 0; id < 5; id++) {
      expect(await minutesOf(store, id), [4, 3]);
    }
    expect((await store.purge(before: t0.add(const Duration(hours: 1)))).valueOrNull, 10);
    expect(await minutesOf(store, 0), isEmpty);
    await store.record(attempt(0, 1));
    expect(await minutesOf(store, 0), [1]);
  });

  test('enabledFor gives the subscriptions in the sequence of the ids, whatever the sequence of save', () async {
    for (final id in [5, 12, 1, 30, 7, 2]) {
      await store.save(subscription(id));
    }
    await store.disable(const SubscriptionId('sub_7'), at: t0, reason: 'failing');
    await store.delete(const SubscriptionId('sub_2'));
    final ids = [for (final s in (await store.enabledFor('product.changed')).valueOrNull!) s.id];
    expect(ids, ['sub_1', 'sub_12', 'sub_30', 'sub_5']);
    expect(await store.enabledFor('other.type'), isA<Pass<List<WebhookSubscription>>>());
  });
}
