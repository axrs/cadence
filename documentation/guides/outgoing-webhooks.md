# Outgoing webhooks

Send the events of your app to the endpoints of your customers: sign each delivery as Standard Webhooks, send it
in a job, try again with a backoff, and disable an endpoint that fails for days.

## When to use it

Use it when your customers want to know about a change at once, and they give you a URL. For the events that the
services of your own company consume, use the outbox and a broker. To take the webhooks of a provider, see
[Incoming webhooks](webhooks.md).

A delivery follows the [Standard Webhooks](https://www.standardwebhooks.com) specification. Each request has the
headers `webhook-id`, `webhook-timestamp` and `webhook-signature`, and the body is the JSON text
`{"type", "timestamp", "data"}`. Each attempt of one message sends the same id and the same body, so a customer
can deduplicate on `webhook-id`.

## Setup

Add `cadence_webhooks`. `OutgoingWebhooks` reads the subscriptions and keeps the log of the attempts in the stores
that your dependencies give:

<!-- sample: ../samples/lib/guides/outgoing_webhooks.dart#setup -->
```dart
/// The outgoing webhooks of the app. Add `webhookJobs(webhooks)` to the `JobRegistry` of the app.
final webhooks = OutgoingWebhooks<ShippingDeps>(
  subscriptions: (deps) => deps.store,
  deliveries: (deps) => deps.store,
  // Tell the customer that their endpoint gets no more events.
  onDisabled: (notice, deps) async {
    deps.disabled.add(notice.subscription.id);
    return const Pass(null);
  },
);
```

A handler records the event. The event goes out only if the work of the request commits:

<!-- sample: ../samples/lib/guides/outgoing_webhooks.dart#record -->
```dart
/// `POST /orders/:orderId/ship`. The handler records the event `order.shipped`.
const shipOrder = Endpoint<String>.post(
  '/orders/:orderId/ship',
  name: 'ShipOrder',
  incoming: RequestContract(name: 'IncomingShipOrder', read: _readOrder),
  authentication: .none,
  idempotency: Idempotency.notApplicable(reason: 'a second call ships nothing'),
  responses: {204: ResponseSpec.empty()},
);

Checked<String> _readOrder(RequestReader r) {
  final id = r.path('orderId', const TextRule(minLength: 1, maxLength: 64));
  return r.build(() => id.value);
}

/// Ships the order. The webhook goes out only if the work commits.
final class ShipOrderHandler extends ActionHandler<String> {
  /// Makes the handler that records the events of [webhooks].
  const ShipOrderHandler(this.webhooks);

  /// The outgoing webhooks of the app.
  final OutgoingWebhooks<ShippingDeps> webhooks;

  @override
  Future<Reply> handle(String orderId, RequestContext ctx) async {
    ctx.effects.webhook(webhooks, 'order.shipped', {'orderId': orderId});
    return const Reply.noContent();
  }
}
```

Add the two jobs of the webhooks to the jobs of the app:

<!-- sample: ../samples/lib/guides/outgoing_webhooks.dart#app -->
```dart
/// The routes of the app.
final shippingRoutes = [Route<String, ShippingDeps>.of(shipOrder, (_) => ShipOrderHandler(webhooks))];

/// The jobs of the app: the fan-out job and the delivery job of the webhooks, and the other jobs of the app.
final shippingJobs = JobRegistry<ShippingDeps>([...webhookJobs(webhooks)]);
```

Then:

1. The fan-out job reads the enabled subscriptions of the event type, and records one delivery job for each.
   A subscription with the type `*` gets each event.
2. The delivery job signs the body with each secret of the subscription, and sends it with a timeout of 10
   seconds. It keeps each attempt in the log.
3. A `2xx` is a delivery. Each other status, a timeout and a redirect are failures. The job tries again: 32
   attempts, with a wait from 30 seconds to 12 hours.
4. If a subscription has no delivery for 5 days (`disableAfter`), the job disables it and calls `onDisabled`.

The JSON codec of cadence writes the data of each message, as it writes a JSON response. Thus a timestamp, bytes
and a decimal become text. If the codec cannot write a value, for example an infinite number, the request fails
with `500` when it settles, and no message goes out.

## Events with a contract

`ctx.effects.webhook` takes Data, so no tool can show its events. Declare each event with a `WebhookEvent`: its
type and the contract of its data. `webhooks.effects` gives an outbox route for each event, and a handler records the
value of the event as an effect:

<!-- sample: ../samples/lib/guides/outgoing_webhooks.dart#events -->
```dart
/// The data of the event `order.shipped`.
final class OrderShipped {
  /// Makes the event of the order [orderId].
  const OrderShipped(this.orderId);

  /// The id of the order.
  final String orderId;

  /// The contract of the data. The AsyncAPI document shows its schema.
  static const contract = Contract<OrderShipped>(name: 'OrderShipped', schema: ObjectRule(_read), toData: _toData);

  static Checked<OrderShipped> _read(ObjectReader f) {
    final id = f.required('orderId', const TextRule(minLength: 1, maxLength: 64));
    return f.build(() => OrderShipped(id.value));
  }

  static Object? _toData(OrderShipped e) => {'orderId': e.orderId};
}

/// The event type and the contract of its data.
const orderShipped = WebhookEvent<OrderShipped>('order.shipped', OrderShipped.contract);

/// The webhooks with their events. A handler records an event with `ctx.effects.record(OrderShipped(id))`.
final typedWebhooks = OutgoingWebhooks<ShippingDeps>(
  subscriptions: (deps) => deps.store,
  deliveries: (deps) => deps.store,
  events: const [orderShipped],
);

/// The effects of the app: one outbox route for each event. Give the same job store as the `Jobs` of the app.
EffectRegistry<ShippingDeps> shippingEffects(JobStore Function(ShippingDeps deps) jobs) =>
    EffectRegistry(webhookRoutes(typedWebhooks, store: jobs));
```

`cadence openapi --asyncapi` then shows each event as a channel, with the event type as its address and the schema
of its contract. After the commit, the relay enqueues the fan-out job with the id of the effect as the id of the job.

## Subscriptions and stores

A `WebhookSubscription` has an id, the URL, the secrets, the event types, and its state. Make a secret with
`StandardWebhookSigner.newSecret()`, and show it to the customer one time. During a rotation, give the old secret
and the new secret: each delivery has a signature for each one.

| Store | Package | Tables |
|---|---|---|
| `InMemoryWebhookStore` | `cadence_webhooks` | None. For tests and the local machine. |
| `PgWebhookStore` | `cadence_sql` | `cadence_webhook_subscriptions.sql` and `cadence_webhook_attempts.sql` in `lib/sql/postgres`. |
| `DynamoWebhookStore` | `cadence_aws` | `subscriptionsDefinition` and `attemptsDefinition`. |

Each store passes `runWebhookStoreConformance` of `package:cadence_test/webhooks.dart`. Run the suite on your own
store too. Delete the old attempts with `purge(before:)` in a scheduled job.

A handler that saves or changes a subscription runs inside the work of the request. On Postgres, give it
`PgWebhookStore(pool, tx: tx)` with the transaction of the request, from `bind`. Then the change uses the connection
of the request, and a rollback discards it. Give the delivery worker a store with no transaction.

## Security

- The delivery job does not send to a private, loopback, link-local or shared address. Thus a customer cannot
  make your service call your own network. Give `allowPrivateAddresses: true` only in a test or on the local
  machine.
- The check also refuses reserved addresses, and an IPv6 address that contains a private IPv4 address: NAT64,
  6to4, IPv4-mapped and IPv4-compatible.
- The client looks up the host one time, and connects to the address that it checked. A DNS server that gives a
  public address first and a private address next cannot move the request to your network.
- The job does not follow a redirect.
- The secrets of the subscriptions are signing secrets. Give access to their table only to the service.

## The receiver

A customer that uses cadence verifies a delivery with the Standard Webhooks preset:

<!-- sample: ../samples/lib/guides/outgoing_webhooks.dart#receive -->
```dart
/// The endpoint of a customer that gets the webhooks. The preset verifies the headers of Standard Webhooks.
StandardWebhookAuthenticator<List<String>> receiver({Clock clock = const Clock.system()}) =>
    StandardWebhookAuthenticator<List<String>>(
      provider: 'shop',
      clock: clock,
      // The secrets of the subscription, from the dependencies. Give two during a rotation.
      secrets: (secrets) => secrets,
    );
```

`cadence webhook send standard <type> --secret whsec_…` sends a signed sample to an endpoint, so a customer can test
the receiver on the local machine.

## Tests

Give a fake `post` and a fake `resolve`, and run the jobs with `app.jobs.runUntilSettled()`. The test can verify the
signature with the receiver:

<!-- sample: ../samples/test/outgoing_webhooks_test.dart#test -->
```dart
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
```

## Limits

- The AsyncAPI document shows only the events of `WebhookEvent`, not the types that `ctx.effects.webhook` sends.
- No portal for the customers, and no fan-out to more than one region.
- `DynamoWebhookStore` finds the subscriptions of a type with a `Scan`. It fits some thousands of subscriptions.
