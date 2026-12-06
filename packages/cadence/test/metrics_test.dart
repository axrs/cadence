import 'dart:convert';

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

/// An export that keeps each measurement.
final class _Keep implements MetricExport {
  final metrics = <Metric>[];

  @override
  void record(Metric metric) => metrics.add(metric);
}

/// An export that throws.
final class _Throws implements MetricExport {
  const _Throws();

  @override
  void record(Metric metric) => throw StateError('the agent is down');
}

RawRequest _get(String path) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse(path),
  headers: const Headers.empty(),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

const _metric = Metric(
  'cadence.issues',
  .counter,
  1,
  dimensions: {'code': 'cadence.not_found', 'status': '404'},
);

void main() {
  group('MetricsInterceptor', () {
    late _Keep keep;
    setUp(() async {
      keep = _Keep();
      final app = App.build<String, String>(
        routes: [Route<String, String>.of(_getProduct, (_) => const _Empty())],
        root: 'root',
        interceptors: [MetricsInterceptor(keep)],
        observability: Observability(logs: LogPolicy.json(write: (_) {})),
      ).valueOrNull!;
      await app.handle(_get('/products/prd_1'));
      await app.handle(_get('/products/prd_2'));
      await app.handle(_get('/orders/1'));
    });

    test('gives no metric for a request with no route, because it does not reach the interceptors', () {
      expect(keep.metrics, hasLength(2));
    });

    test('gives the duration as a histogram in milliseconds', () {
      final metric = keep.metrics.first;
      expect((metric.name, metric.kind, metric.unit), ('http.server.request.duration', MetricKind.histogram, 'ms'));
      expect(metric.value, greaterThanOrEqualTo(0));
    });

    test('gives the route template, never the raw path', () {
      final dimensions = {'method': 'GET', 'route': '/products/:productId', 'status': '204', 'version': '1'};
      expect(keep.metrics.map((metric) => metric.dimensions), [dimensions, dimensions]);
    });
  });

  test('an export that throws does not change the response', () async {
    final app = App.build<String, String>(
      routes: [Route<String, String>.of(_getProduct, (_) => const _Empty())],
      root: 'root',
      interceptors: [const MetricsInterceptor(_Throws())],
      observability: Observability(logs: LogPolicy.json(write: (_) {})),
    ).valueOrNull!;
    expect((await app.handle(_get('/products/prd_1'))).response.status, 204);
  });

  test('MetricExport.stdout writes one JSON object on each line', () {
    final lines = <String>[];
    MetricExport.stdout(write: lines.add).record(_metric);
    expect(jsonDecode(lines.single), {
      'metric': 'cadence.issues',
      'kind': 'counter',
      'value': 1,
      'dimensions': {'code': 'cadence.not_found', 'status': '404'},
    });
    MetricExport.stdout(write: (_) => throw StateError('closed')).record(_metric);
    const MetricExport.none().record(_metric);
  });

  test('MetricExport.composite gives each measurement to each export, also after an export that throws', () {
    final first = _Keep();
    final second = _Keep();
    MetricExport.composite([first, const _Throws(), second]).record(_metric);
    expect(first.metrics, [_metric]);
    expect(second.metrics, [_metric]);
    expect('$_metric', 'Metric(cadence.issues counter 1 {code: cadence.not_found, status: 404})');
  });
}
