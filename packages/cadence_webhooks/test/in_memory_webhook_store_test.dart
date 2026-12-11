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

Future<List<int>> minutesOf(InMemoryWebhookStore store, int subscription, {int limit = 50}) async =>
    (await store.attempts(
      SubscriptionId('sub_$subscription'),
      limit: limit,
    )).valueOrNull!.map((a) => a.attempt).toList();

/// Records an attempt at each of the [minutes] for each subscription of the [ids], minute after minute.
Future<void> _recordAll(InMemoryWebhookStore store, List<int> ids, {required List<int> minutes}) => Future.forEach(
  minutes,
  (minute) => Future.forEach(ids, (id) => store.record(attempt(id, minute))),
);

void main() {
  runWebhookStoreConformance('InMemoryWebhookStore', () async => InMemoryWebhookStoreUnderTest());

  late InMemoryWebhookStore store;
  setUp(() => store = InMemoryWebhookStore());

  group('with the attempts of 20 subscriptions, recorded out of sequence', () {
    setUp(() => _recordAll(store, List.generate(20, (id) => id), minutes: [7, 2, 9, 4, 1, 6, 3, 8, 5]));

    test('the attempts come back newest first for each subscription', () async {
      final minutes = await Future.wait(List.generate(20, (id) => minutesOf(store, id)));
      expect(minutes, everyElement([9, 8, 7, 6, 5, 4, 3, 2, 1]));
    });

    test('the attempts stop at the limit', () async {
      expect(await minutesOf(store, 3, limit: 2), [9, 8]);
    });

    test('a subscription with no attempts has none', () async {
      expect(await minutesOf(store, 20), isEmpty);
    });
  });

  group('purge of 5 subscriptions with 4 attempts each', () {
    setUp(() => _recordAll(store, List.generate(5, (id) => id), minutes: [3, 1, 4, 2]));

    test('removes the old attempts of each subscription, and keeps the sequence of the others', () async {
      expect((await store.purge(before: t0.add(const Duration(minutes: 3)))).valueOrNull, 10);
      final minutes = await Future.wait(List.generate(5, (id) => minutesOf(store, id)));
      expect(minutes, everyElement([4, 3]));
    });

    test('of all the attempts, lets a subscription record again', () async {
      expect((await store.purge(before: t0.add(const Duration(hours: 1)))).valueOrNull, 20);
      expect(await minutesOf(store, 0), isEmpty);
      await store.record(attempt(0, 1));
      expect(await minutesOf(store, 0), [1]);
    });
  });

  test('enabledFor gives the subscriptions in the sequence of the ids, whatever the sequence of save', () async {
    await Future.forEach([5, 12, 1, 30, 7, 2], (id) => store.save(subscription(id)));
    await store.disable(const SubscriptionId('sub_7'), at: t0, reason: 'failing');
    await store.delete(const SubscriptionId('sub_2'));
    final ids = (await store.enabledFor('product.changed')).valueOrNull!.map((s) => s.id);
    expect(ids, ['sub_1', 'sub_12', 'sub_30', 'sub_5']);
    expect(await store.enabledFor('other.type'), isA<Pass<List<WebhookSubscription>>>());
  });
}
