@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';
import 'package:test/test.dart';

/// The data of the event `product.changed`.
final class _ProductChanged {
  const _ProductChanged(this.id, this.price);
  final String id;
  final int price;

  static const contract = Contract<_ProductChanged>(name: 'ProductChanged', schema: ObjectRule(_read), toData: _toData);

  static Checked<_ProductChanged> _read(ObjectReader f) {
    final id = f.required('id', const TextRule(minLength: 1));
    final price = f.required('price', const Integer(min: 0));
    return f.build(() => _ProductChanged(id.value, price.value));
  }

  static Object? _toData(_ProductChanged e) => {'id': e.id, 'price': e.price};
}

const _productChanged = WebhookEvent<_ProductChanged>('product.changed', _ProductChanged.contract);

final class _Deps {
  _Deps(this.webhooks, this.jobStore);
  final OutgoingWebhooks<_Deps> webhooks;
  final FakeJobStore jobStore;
  final store = InMemoryWebhookStore();
}

const _changeProduct = Endpoint<void>(
  name: 'ChangeProduct',
  method: HttpMethod.post,
  path: '/products/prd_1',
  incoming: RequestContract<void>(name: 'IncomingChangeProduct', read: _readNothing),
  authentication: .none,
  idempotency: Idempotency.notApplicable(reason: 'a test of the webhooks'),
  responses: {204: ResponseSpec.empty()},
);

Checked<void> _readNothing(RequestReader r) => r.build(() {});

final class _ChangeProduct extends ActionHandler<void> {
  const _ChangeProduct();

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async {
    ctx.effects.record(const _ProductChanged('prd_1', 1999));
    return const Reply.noContent();
  }
}

const _secret = 'whsec_c3Vic2NyaXB0aW9uIHNpZ25pbmcga2V5';

void main() {
  test('a recorded event goes to its subscriptions with the data of its contract', () async {
    final clock = MkClock(DateTime.utc(2026, 12, 13, 9));
    final sent = <String>[];
    final webhooks = OutgoingWebhooks<_Deps>(
      subscriptions: (d) => d.store,
      deliveries: (d) => d.store,
      post: (url, headers, body, {required timeout}) async {
        sent.add(utf8.decode(body));
        return const Pass(204);
      },
      resolve: (host) async => Pass([InternetAddress('203.0.113.9')]),
      events: const [_productChanged],
    );
    final deps = _Deps(webhooks, FakeJobStore(now: clock.now));
    await deps.store.save(
      WebhookSubscription(
        id: const SubscriptionId('sub_1'),
        url: Uri.parse('https://a.example.com/hooks'),
        secrets: const [_secret],
        eventTypes: const {'product.changed'},
      ),
    );
    final app = MkApp<_Deps>(
      routes: [Route.of(_changeProduct, (d) => const _ChangeProduct())],
      deps: deps,
      jobs: Jobs(registry: JobRegistry(webhookJobs(webhooks)), store: (d) => d.jobStore),
      effects: EffectHandling(registry: EffectRegistry(webhookRoutes(webhooks, store: (d) => d.jobStore))),
      clock: clock,
    );

    expect(await app.send(MkRequest.post('/products/prd_1')), hasStatus(204));
    await app.jobs.runUntilSettled();

    expect(sent, hasLength(1));
    expect(jsonDecode(sent.single), {
      'type': 'product.changed',
      'timestamp': '2026-12-13T09:00:00.000Z',
      'data': {'id': 'prd_1', 'price': 1999},
    });
  });

  test('each event gives an outbox route with its type as the name and the schema of its contract', () {
    final webhooks = OutgoingWebhooks<Object?>(
      subscriptions: (_) => InMemoryWebhookStore(),
      deliveries: (_) => InMemoryWebhookStore(),
      events: const [_productChanged],
    );
    final route = webhookRoutes(webhooks, store: (_) => FakeJobStore(now: DateTime.now)).single;
    expect((route.name, route.delivery), ('product.changed', EffectDelivery.outbox));
    expect(route.describe()?.toData(), _ProductChanged.contract.describe().toData());
  });
}
