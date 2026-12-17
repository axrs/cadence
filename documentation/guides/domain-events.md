# Domain events on a broker

Publish the events of your app to EventBridge, SNS, SQS or a broker of your own, after the commit, at least one time,
with an id that a consumer can deduplicate.

## When to use it

Use it for an event that other services consume: a product was added, an order was paid. The outbox keeps the
event in the transaction of the request, so the event goes out only if the data commits, and a relay delivers it
again after a failure. For the endpoints of your customers, see [Outgoing webhooks](outgoing-webhooks.md).

## Setup

`EffectRoute.publish` gives each event of a contract to an `EventPublisher`, as a
[CloudEvents 1.0](https://cloudevents.io) envelope:

<!-- sample: ../samples/lib/guides/domain_events.dart#route -->
```dart
/// The effects of the catalog. The relay gives each `ProductAdded` to the publisher, through the outbox.
final catalogEffects = EffectRegistry<CatalogDeps>([
  EffectRoute.publish<ProductAdded, CatalogDeps>(
    ProductAdded.contract,
    publisher: (deps) => deps.events,
    topic: 'catalog-events',
    source: '/catalog_service',
    // The events of one product go out in sequence. A FIFO queue gets the id as its group.
    orderingKey: (event) => event.productId,
  ),
]);
```

The events with one ordering key go out in the sequence that the handlers recorded them. This also applies to two
events of one request in the same millisecond: the ids of the effects of a request sort in the sequence of `record`.

| Field | Value |
|---|---|
| `id` | The id of the effect. Each attempt of one event has the same id |
| `type` | The name of the contract |
| `source` | The `source` of the route |
| `time` | The time that the handler recorded the event |
| `traceparent` | The trace of the request, if the request has one |
| `data` | The Data of the event, from its contract |

A handler records the event as an effect:

<!-- sample: ../samples/lib/guides/domain_events.dart#handler -->
```dart
/// `POST /products/:productId`. The handler records the event. It goes out only if the work commits.
const addProduct = Endpoint<String>.post(
  '/products/:productId',
  name: 'AddProduct',
  incoming: RequestContract(name: 'IncomingAddProduct', read: _readProduct),
  authentication: .none,
  idempotency: Idempotency.notApplicable(reason: 'a second call adds nothing'),
  responses: {204: ResponseSpec.empty()},
);

Checked<String> _readProduct(RequestReader r) {
  final id = r.path('productId', const TextRule(minLength: 1, maxLength: 64));
  return r.build(() => id.value);
}

/// Adds the product, and records the event.
final class AddProductHandler extends ActionHandler<String> {
  /// Makes the handler.
  const AddProductHandler();

  @override
  Future<Reply> handle(String productId, RequestContext ctx) async {
    ctx.effects.record(ProductAdded(productId: productId, name: 'Kettle'));
    return const Reply.noContent();
  }
}
```

## Publishers

| Publisher | Package | The topic of the route | A FIFO topic or queue |
|---|---|---|---|
| `EventBridgePublisher` | `cadence_aws` | The name or the ARN of the bus | Not applicable |
| `SnsPublisher` | `cadence_aws` | The ARN of the topic | The group is the ordering key; the deduplication id is the event id |
| `SqsPublisher` | `cadence_aws` | The URL of the queue | The group is the ordering key; the deduplication id is the event id |
| Your own | Your app | Any name | Your choice |

The AWS publishers write the CloudEvent with the JSON codec of cadence, so a timestamp, bytes and a decimal of the
data become text, as in a JSON response. If the codec cannot write a value, the publisher gives a `Fail` and sends
nothing. The AWS publishers sign each call with SigV4 and the credentials of the role. They need no SDK:

<!-- sample: ../samples/lib/guides/domain_events.dart#aws -->
```dart
/// Gives the publisher to EventBridge from the environment of the process: the credentials and the region.
///
/// On AWS Lambda, the role of the function must allow `events:PutEvents` on the bus.
Checked<EventPublisher> eventBridge() => EventBridgeClient.fromEnvironment().map(EventBridgePublisher.new);
```

EventBridge puts the whole CloudEvent in `detail`, so a rule can match `detail.data`. For a broker that cadence
does not have, write a publisher. It does not throw, and it gives a `Fail` when the broker refuses the event:

<!-- sample: ../samples/lib/guides/domain_events.dart#kafka -->
```dart
/// The part of a Kafka client that the app uses. The app gives a real client, for example from a package of
/// pub.dev.
abstract interface class KafkaProducer {
  /// Sends the [value] with the [key] to the [topic]. A failure gives a `Fail`. The function does not throw.
  Future<Checked<void>> send(String topic, {required String key, required String value});
}

/// A publisher of the app to Kafka. The key of the message is the ordering key, so Kafka keeps the sequence.
final class KafkaPublisher implements EventPublisher {
  /// Makes the publisher with the [producer].
  const KafkaPublisher(this.producer);

  /// The client of Kafka.
  final KafkaProducer producer;

  @override
  Future<Checked<void>> publish(CloudEvent event) =>
      producer.send(event.topic, key: event.orderingKey ?? event.id, value: jsonEncode(event.toData()));
}
```

## Delivery

1. The engine adds the event to the outbox, in the transaction of the request.
2. After the commit, the relay claims the event, and calls the publisher.
3. If the publisher gives a `Fail`, the relay tries again with a backoff, and keeps the same id.

Thus a consumer can get an event two times. Drop an event with an id that you saw before.

On Postgres, `PgOutboxStore` sends `NOTIFY cadence_outbox` at the commit. Give the signals of `PgOutboxWake` to
the relay, and it claims the event at once, not at its next poll. A lost notification costs one poll:

<!-- sample: ../samples/lib/guides/domain_events.dart#wake -->
```dart
/// Gives the options of the relay on Postgres: a poll of 5 seconds, and a claim at once after each commit.
Future<Checked<RelayOptions>> relayOnPostgres(pg.Endpoint database) async => (await PgOutboxWake.open(
  database,
)).map((wake) => RelayOptions(idle: const Duration(seconds: 5), wake: wake.signals));
```

`cadence openapi --asyncapi` gives the topic of each route as the address of its channel.

## Tests

`FakeEventPublisher` of `cadence_test` keeps each event. `app.jobs.relay()` delivers the outbox:

<!-- sample: ../samples/test/domain_events_test.dart#test -->
```dart
test('an added product goes to the publisher as a CloudEvent, after the commit', () async {
  final publisher = FakeEventPublisher();
  final app = MkApp<CatalogDeps>(
    routes: [Route<String, CatalogDeps>.of(addProduct, (_) => const AddProductHandler())],
    deps: CatalogDeps(publisher),
    effects: EffectHandling(registry: catalogEffects),
  );

  expect(await app.send(MkRequest.post('/products/prd_1')), hasStatus(204));
  expect(publisher.events, isEmpty, reason: 'the relay publishes the event');
  await app.jobs.relay();

  final event = publisher.on('catalog-events').single;
  expect((event.type, event.source, event.orderingKey), ('ProductAdded', '/catalog_service', 'prd_1'));
  expect(event.data, {'productId': 'prd_1', 'name': 'Kettle'});
});
```

## Limits

- cadence has no client of Kafka, NATS, RabbitMQ or Google Pub/Sub. Write a publisher, as above.
- DynamoDB streams do not wake the relay. On DynamoDB, the relay finds an event at its poll.
- No schema registry. The AsyncAPI document describes the events.
