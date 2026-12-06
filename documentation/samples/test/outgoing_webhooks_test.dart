import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/guides/outgoing_webhooks.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';
import 'package:test/test.dart';

void main() {
  test('the app builds with the routes and the jobs of the webhooks', () {
    final app = MkApp<ShippingDeps>(
      routes: shippingRoutes,
      deps: ShippingDeps(InMemoryWebhookStore()),
      jobs: Jobs(registry: shippingJobs),
    );
    expect(app.app.jobRegistry.jobs.map((job) => job.name), containsAll(['WebhookFanOut', 'DeliverWebhook']));
  });

  test('each event of the webhooks gives an outbox route with the schema of its contract', () {
    final route = shippingEffects((_) => FakeJobStore(now: DateTime.now)).routes.single;
    expect((route.name, route.delivery), ('order.shipped', EffectDelivery.outbox));
    expect(route.describe()?.toData(), OrderShipped.contract.describe().toData());
  });

  // #docregion test
  test('a shipped order goes to each subscription of order.shipped, signed', () async {
    final clock = MkClock(DateTime.utc(2026, 12, 13, 9));
    final sent = <(Uri, Map<String, String>, List<int>)>[];
    final testHooks = OutgoingWebhooks<ShippingDeps>(
      subscriptions: (deps) => deps.store,
      deliveries: (deps) => deps.store,
      // The fake endpoint keeps each request, and answers 204.
      post: (url, headers, body, {required timeout}) async {
        sent.add((url, headers, body));
        return const Pass(204);
      },
      resolve: (host) async => Pass([InternetAddress('203.0.113.9')]),
    );
    final deps = ShippingDeps(InMemoryWebhookStore());
    final secret = StandardWebhookSigner.newSecret();
    await deps.store.save(
      WebhookSubscription(
        id: const SubscriptionId('sub_1'),
        url: Uri.parse('https://customer.example.com/hooks'),
        secrets: [secret],
        eventTypes: const {'order.shipped'},
      ),
    );
    final app = MkApp<ShippingDeps>(
      routes: [Route<String, ShippingDeps>.of(shipOrder, (_) => ShipOrderHandler(testHooks))],
      deps: deps,
      jobs: Jobs(registry: JobRegistry(webhookJobs(testHooks))),
      clock: clock,
    );

    expect(await app.send(MkRequest.post('/orders/ord_1/ship')), hasStatus(204));
    await app.jobs.runUntilSettled();

    final (url, headers, body) = sent.single;
    expect(url.host, 'customer.example.com');
    expect(jsonDecode(utf8.decode(body)), containsPair('data', {'orderId': 'ord_1'}));
    expect(headers.keys, containsAll(['webhook-id', 'webhook-timestamp', 'webhook-signature']));
    final outcome = await receiver(clock: clock).authenticate(
      RawRequest(
        method: HttpMethod.post,
        uri: url,
        headers: Headers.of(headers),
        body: RequestBody.bytes(body),
        meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
      ),
      [secret],
    );
    expect(outcome, isA<Authenticated>());
  });
  // #enddocregion test
}
