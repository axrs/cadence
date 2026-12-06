import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<String> _readId(RequestReader r) {
  final id = r.path('productId', const TextRule());
  return r.build(() => id.value);
}

const _getProduct = Endpoint<String>.get(
  '/products/:productId',
  name: 'GetProduct',
  incoming: RequestContract<String>(name: 'IncomingGetProduct', read: _readId),
  authentication: .none,
  responses: {204: ResponseSpec.empty()},
);

final class _Empty extends ActionHandler<String> {
  const _Empty();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => const Reply.noContent();
}

RawRequest _get(String path) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse(path),
  headers: const Headers.empty(),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

void main() {
  test('nameOf puts the dimensions in braces, with the keys in alphabetical order', () {
    expect(MetricRegistry.nameOf('cadence.issues', const {}), 'cadence.issues');
    expect(
      MetricRegistry.nameOf('cadence.issues', const {'status': '404', 'code': 'cadence.not_found'}),
      'cadence.issues{code=cadence.not_found,status=404}',
    );
  });

  group('the registry', () {
    late MetricRegistry registry;
    setUp(() async {
      registry = MetricRegistry(random: Random(1));
      final app = App.build<String, String>(
        routes: [Route<String, String>.of(_getProduct, (_) => const _Empty())],
        root: 'root',
        work: const UnitOfWork.none(reason: 'test'),
        observability: Observability(
          logs: LogPolicy.json(write: (_) {}),
          metrics: registry,
        ),
      ).valueOrNull!;
      await app.handle(_get('/products/prd_1'));
      await app.handle(_get('/products/prd_2'));
      await app.handle(_get('/orders/1'));
    });

    test('records the duration of each request, with the status class', () {
      final timers = registry.toData()['timers']! as Map<String, Object?>;
      expect(timers.keys, [
        'http.server.request.duration{method=GET,route=/products/:productId,status=2xx,version=1}',
        'http.server.request.duration{method=GET,route=unmatched,status=4xx,version=1}',
      ]);
      expect((timers.values.first! as Map)['count'], 2);
    });

    test('records each issue as a meter', () {
      final meters = registry.toData(filter: 'cadence.issues')['meters']! as Map<String, Object?>;
      expect(meters.keys, ['cadence.issues{code=cadence.not_found,source=resource,status=404}']);
      expect((meters.values.single! as Map)['count'], 1);
    });
  });

  test('a gauge keeps the last value, and a histogram with no unit is not a timer', () {
    final registry = MetricRegistry(random: Random(1))
      ..record(const Metric('cadence.outbox.pending', .gauge, 3))
      ..record(const Metric('cadence.outbox.pending', .gauge, 5))
      ..record(const Metric('body.size', .histogram, 120, unit: 'By'))
      ..record(const Metric('cadence.effects', .counter, 2, dimensions: {'outcome': 'recorded'}));
    final data = registry.toData();
    expect(data['gauges'], {
      'cadence.outbox.pending': {'value': 5},
    });
    expect((data['histograms']! as Map).keys, ['body.size']);
    expect(data['timers'], isEmpty);
    expect(((data['meters']! as Map)['cadence.effects{outcome=recorded}'] as Map)['count'], 2);
  });
}
