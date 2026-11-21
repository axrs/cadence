/// The samples of the guide to domain events on a broker.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sql/cadence_sql.dart';
import 'package:postgres/postgres.dart' as pg;

/// The event that the catalog publishes when it adds a product.
final class ProductAdded {
  /// Makes the event.
  const ProductAdded({required this.productId, required this.name});

  /// The id of the product.
  final String productId;

  /// The name of the product.
  final String name;

  /// The contract of the event. Its name is the `type` of the CloudEvent.
  static const contract = Contract<ProductAdded>(name: 'ProductAdded', schema: ObjectRule(_read), toData: _toData);

  static Checked<ProductAdded> _read(ObjectReader f) {
    final id = f.required('productId', const TextRule(minLength: 1, maxLength: 64));
    final name = f.required('name', const TextRule(minLength: 1, maxLength: 200));
    return f.build(() => ProductAdded(productId: id.value, name: name.value));
  }

  static Object? _toData(ProductAdded e) => {'productId': e.productId, 'name': e.name};
}

/// The dependencies of the sample.
final class CatalogDeps {
  /// Makes the dependencies with the publisher of the [events].
  const CatalogDeps(this.events);

  /// The publisher of the events.
  final EventPublisher events;
}

// #docregion route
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
// #enddocregion route

// #docregion handler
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
// #enddocregion handler

// #docregion aws
/// Gives the publisher to EventBridge from the environment of the process: the credentials and the region.
///
/// On AWS Lambda, the role of the function must allow `events:PutEvents` on the bus.
Checked<EventPublisher> eventBridge() => EventBridgeClient.fromEnvironment().map(EventBridgePublisher.new);
// #enddocregion aws

// #docregion kafka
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
// #enddocregion kafka

// #docregion wake
/// Gives the options of the relay on Postgres: a poll of 5 seconds, and a claim at once after each commit.
Future<Checked<RelayOptions>> relayOnPostgres(pg.Endpoint database) async => (await PgOutboxWake.open(
  database,
)).map((wake) => RelayOptions(idle: const Duration(seconds: 5), wake: wake.signals));
// #enddocregion wake
