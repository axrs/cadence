/// Tests the webhooks of the shop: a changed product goes to the subscriptions of `product.changed`, signed.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

import 'support/a_product.dart';
import 'support/shop_app.dart';

/// One request that the fake endpoint of a customer got.
typedef _Sent = ({Uri url, Map<String, String> headers, String body});

const _secret = 'whsec_c3Vic2NyaXB0aW9uIHNpZ25pbmcga2V5';

void main() {
  late MkClock clock;
  late InMemoryWebhookStore store;
  late List<_Sent> sent;
  late Map<String, int> statuses;
  late MkApp<ShopDeps> app;

  setUp(() {
    clock = MkClock(DateTime.utc(2026, 12, 13, 9));
    store = InMemoryWebhookStore();
    sent = [];
    statuses = {};
    final jobs = FakeJobStore(now: clock.now);
    final webhooks = ShopWebhooks(
      jobs: jobs,
      subscriptions: store,
      deliveries: store,
      post: (url, headers, body, {required timeout}) async {
        sent.add((url: url, headers: headers, body: utf8.decode(body)));
        return Pass(statuses[url.host] ?? 204);
      },
      resolve: (host) async => Pass([InternetAddress('203.0.113.9')]),
    );
    app = MkApp<ShopDeps>(
      routes: shopRoutes,
      deps: ShopDeps.fake(
        products: InMemoryProductStore([aProduct()], () => DateTime.utc(2026, 12, 13, 9)),
        webhooks: webhooks,
      ),
      work: FakeUnitOfWork<ShopDeps>(),
      effects: EffectHandling(registry: webhooks.effects),
      jobs: Jobs(registry: webhooks.jobRegistry, store: (_) => jobs),
      authenticator: staffAuthenticator(),
      clock: clock,
    );
  });

  Future<void> subscribe(String host) => store.save(
    WebhookSubscription(
      id: SubscriptionId('sub_$host'),
      url: Uri.parse('https://$host/hooks'),
      secrets: const [_secret],
      eventTypes: const {'product.changed'},
    ),
  );

  Future<MkResponse> rename(String name) => app.send(
    MkRequest(HttpMethod.patch, '/products/prd_1', data: {'name': name}).contentType('application/merge-patch+json'),
  );

  test('a changed product goes to the subscription, and the customer verifies the signature', () async {
    await subscribe('a.example.com');
    expect(await rename('Desk lamp, brass'), hasStatus(200));
    await app.jobs.runUntilSettled();

    final request = sent.single;
    expect(jsonDecode(request.body), {
      'type': 'product.changed',
      'timestamp': '2026-12-13T09:00:00.000Z',
      'data': {'productId': 'prd_1', 'name': 'Desk lamp, brass', 'status': 'published', 'version': 4},
    });
    final customer = WebhookAuthenticator<List<String>>.standard(provider: 'shop', secrets: (s) => s, clock: clock);
    final outcome = await customer.authenticate(
      RawRequest(
        method: HttpMethod.post,
        uri: request.url,
        headers: Headers.of(request.headers),
        body: RequestBody.bytes(utf8.encode(request.body)),
        meta: const RequestMeta(requestId: RequestId('req_9'), source: 'test'),
      ),
      const [_secret],
    );
    expect(outcome, isA<Authenticated>());
  });

  test('a failed change sends nothing', () async {
    await subscribe('a.example.com');
    expect(await rename(''), hasStatus(422));
    await app.jobs.runUntilSettled();
    expect(sent, isEmpty);
  });

  test('a failing endpoint gets the event again, and is disabled after 5 days', () async {
    statuses['down.example.com'] = 500;
    await subscribe('down.example.com');
    expect(await rename('Desk lamp, brass'), hasStatus(200));
    await app.jobs.runUntilSettled(maxRounds: 200);

    expect(sent.length, greaterThan(5));
    expect(sent.map((s) => s.body).toSet(), hasLength(1), reason: 'each retry sends the same event');
    final after = (await store.find(const SubscriptionId('sub_down.example.com'))).valueOrNull!;
    expect(after.state, SubscriptionState.disabled);
  });
}
