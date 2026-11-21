import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/guides/domain_events.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// A [KafkaProducer] that keeps each message.
final class _Producer implements KafkaProducer {
  final sent = <(String, String, String)>[];

  @override
  Future<Checked<void>> send(String topic, {required String key, required String value}) async {
    sent.add((topic, key, value));
    return const Pass(null);
  }
}

void main() {
  // #docregion test
  test('an added product goes to the publisher as a CloudEvent, after the commit', () async {
    final publisher = FakeEventPublisher();
    final app = MkApp<CatalogDeps>(
      routes: [Route<String, CatalogDeps>.of(addProduct, (_) => const AddProductHandler())],
      dependencies: CatalogDeps(publisher),
      effects: EffectHandling(registry: catalogEffects),
    );

    expect(await app.send(MkRequest.post('/products/prd_1')), hasStatus(204));
    expect(publisher.events, isEmpty, reason: 'the relay publishes the event');
    await app.jobs.relay();

    final event = publisher.on('catalog-events').single;
    expect((event.type, event.source, event.orderingKey), ('ProductAdded', '/catalog_service', 'prd_1'));
    expect(event.data, {'productId': 'prd_1', 'name': 'Kettle'});
  });
  // #enddocregion test

  test('the Kafka publisher sends the CloudEvent with the ordering key as the key', () async {
    final producer = _Producer();
    final event = CloudEvent(
      id: 'eff_1',
      type: 'ProductAdded',
      source: '/catalog_service',
      time: DateTime.utc(2026, 12, 13),
      topic: 'catalog-events',
      data: const {'productId': 'prd_1'},
      orderingKey: 'prd_1',
    );
    expect(await KafkaPublisher(producer).publish(event), isPass());
    final (topic, key, value) = producer.sent.single;
    expect((topic, key), ('catalog-events', 'prd_1'));
    expect(jsonDecode(value), containsPair('id', 'eff_1'));
  });
}
