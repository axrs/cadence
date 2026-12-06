import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// An event that goes to a broker.
final class ProductCreated {
  const ProductCreated(this.productId);
  final String productId;

  static const contract = Contract<ProductCreated>(
    name: 'ProductCreated',
    schema: ObjectRule(_read),
    toData: _toData,
  );

  static Checked<ProductCreated> _read(ObjectReader f) {
    final id = f.required('productId', const TextRule(minLength: 1));
    return f.build(() => ProductCreated(id.value));
  }

  static Object? _toData(ProductCreated e) => {'productId': e.productId};
}

final _at = DateTime.utc(2026, 12, 13, 10);
const _traceparent = '00-0af7651916cd43dd8448eb211c80319c-b7ad6b7169203331-01';

EffectRoute<FakeEventPublisher> _route({String? name}) => EffectRoute.publish<ProductCreated, FakeEventPublisher>(
  ProductCreated.contract,
  publisher: (deps) => deps,
  topic: 'shop-events',
  source: '/shop_service',
  orderingKey: (event) => event.productId,
  name: name,
);

/// The context of the effect `eff_1`, with the [traceparent].
EffectContext _context({String? traceparent}) => EffectContext(
  effectId: const EffectId('eff_1'),
  type: 'ProductCreated',
  requestId: const RequestId('req_1'),
  recordedAt: _at,
  traceparent: traceparent,
);

/// A relay of the [outbox] that tries an effect 3 times, with a wait of 1 second.
OutboxRelay<FakeEventPublisher, FakeEventPublisher> _relay(
  FakeEventPublisher publisher,
  FakeOutboxStore outbox,
  MkClock clock,
) => OutboxRelay<FakeEventPublisher, FakeEventPublisher>(
  root: publisher,
  work: FakeUnitOfWork<FakeEventPublisher>(),
  outbox: (_) => outbox,
  effects: EffectRegistry([_route()]),
  retry: const RetryPolicy(
    maxAttempts: 3,
    backoff: Backoff.exponential(first: Duration(seconds: 1), max: Duration(seconds: 1), jitter: false),
  ),
  clock: clock,
);

/// The envelope of the effect `eff_3`.
final _envelope = EffectEnvelope(
  effectId: const EffectId('eff_3'),
  type: 'ProductCreated',
  data: const {'productId': 'prd_3'},
  eager: false,
  requestId: const RequestId('req_3'),
  endpoint: 'CreateProduct',
  recordedAt: _at,
);

void main() {
  group('the route', () {
    late FakeEventPublisher publisher;
    late Checked<void> result;
    setUp(() async {
      publisher = FakeEventPublisher();
      result = await _route().handle(const ProductCreated('prd_1'), _context(traceparent: _traceparent), publisher);
    });

    test('publishes the event', () {
      expect(result, isPass());
      expect(publisher.on('shop-events').single.orderingKey, 'prd_1');
    });

    test('gives the publisher a CloudEvent with the id of the effect and the trace', () {
      expect(publisher.on('shop-events').single.toData(), {
        'specversion': '1.0',
        'id': 'eff_1',
        'type': 'ProductCreated',
        'source': '/shop_service',
        'time': '2026-12-13T10:00:00.000Z',
        'datacontenttype': 'application/json',
        'traceparent': _traceparent,
        'data': {'productId': 'prd_1'},
      });
    });
  });

  test('the route is an outbox route with the topic', () {
    final route = _route();
    expect((route.name, route.delivery, route.topic), ('ProductCreated', EffectDelivery.outbox, 'shop-events'));
  });

  test('the route has the contract and the ordering key of the event', () {
    final route = _route();
    expect(route.describe()?.name, 'ProductCreated');
    expect(route.encode(const ProductCreated('prd_1')).valueOrNull, {'productId': 'prd_1'});
    expect(route.orderingKeyOf(const ProductCreated('prd_1')), 'prd_1');
  });

  test('the route can have another name', () {
    expect(_route(name: 'ProductCreatedV2').name, 'ProductCreatedV2');
  });

  test('an outbox route that is not for a publisher has no topic', () {
    expect(
      EffectRoute.outbox<ProductCreated, String>(ProductCreated.contract, handle: (_, _, _) async => Checked.ok).topic,
      isNull,
    );
  });

  test('an event with no trace has no traceparent', () async {
    final publisher = FakeEventPublisher();
    await _route().handle(const ProductCreated('prd_2'), _context(), publisher);
    expect(publisher.events.single.toData().containsKey('traceparent'), isFalse);
  });

  test('a publisher that fails makes the relay try the effect again, with the same id', () async {
    final clock = MkClock(_at);
    final outbox = FakeOutboxStore(clock: clock);
    final publisher = FakeEventPublisher()..failWith(Issues.single(const UpstreamFailed('broker')));
    final relay = _relay(publisher, outbox, clock);
    await outbox.append([_envelope]);
    expect((await relay.runOnce()).valueOrNull?.failed, 1);
    publisher.succeed();
    clock.advance(const Duration(seconds: 2));
    expect((await relay.runOnce()).valueOrNull?.delivered, 1);
    expect((publisher.calls, publisher.events.single.id), (2, 'eff_3'));
  });
}
