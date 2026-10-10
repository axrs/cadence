import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<String> _readId(RequestReader r) {
  final id = r.path('productId', const TextRule());
  return r.build(() => id());
}

const _getProduct = Endpoint<String>.get(
  '/products/:productId',
  name: 'GetProduct',
  incoming: RequestContract<String>(name: 'IncomingGetProduct', read: _readId),
  authentication: Authentication.none,
  responses: {204: ResponseSpec.empty()},
);

final class _Empty extends ActionHandler<String> {
  const _Empty();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => const Reply.noContent();
}

final class _Throws extends ActionHandler<String> {
  const _Throws();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => throw StateError('the handler is broken');
}

/// A store that fails each call.
final class _Broken implements TraceStore {
  @override
  Future<Checked<void>> put(StoredTrace trace) async => throw StateError('the disk is full');

  @override
  Future<Checked<StoredTrace?>> find(String requestId) async => const Pass(null);

  @override
  Future<Checked<List<StoredTrace>>> recent({int limit = 50}) async => const Pass([]);
}

RawRequest _get(String path, {String id = 'req_1'}) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse(path),
  headers: const Headers.empty(),
  body: RequestBody.empty(),
  meta: RequestMeta(requestId: id, source: 'test'),
);

DecisionTrace _trace({int status = 200, Node node = Node.isServiceAvailable, Duration took = Duration.zero}) =>
    DecisionTrace(
      requestId: 'req_1',
      startedAt: DateTime.utc(2026),
      duration: took,
      status: status,
      terminalNode: node,
      steps: const [],
    );

App<String, String> _app(TracePolicy traces, {ApiHandler<String> handler = const _Empty()}) =>
    App.build<String, String>(
      routes: [Route<String, String>.of(_getProduct, (_) => handler)],
      root: 'root',
      work: const UnitOfWork.none(reason: 'test'),
      observability: Observability(
        logs: LogPolicy.json(write: (_) {}),
        traces: traces,
      ),
    ).valueOrNull!;

/// Handles the request, and runs the work after the response.
Future<RawResponse> _send(App<String, String> app, RawRequest request) async {
  final handled = await app.handle(request);
  await handled.afterResponse?.call();
  return handled.response;
}

void main() {
  group('TraceSampling', () {
    final request = _get('/products/prd_1');

    test('the first rule whose condition is true decides', () {
      final sampling = TraceSampling.rules([
        KeepWhen.status(atLeast: 500),
        KeepWhen.status(atLeast: 400, rate: 0),
        KeepWhen.slowerThan(const Duration(seconds: 2)),
      ]);
      expect(sampling.keeps(_trace(status: 503), request), isTrue);
      expect(sampling.keeps(_trace(status: 404, took: const Duration(seconds: 3)), request), isFalse);
      expect(sampling.keeps(_trace(took: const Duration(seconds: 3)), request), isTrue);
      expect(sampling.keeps(_trace(), request), isFalse, reason: 'no rule is true');
    });

    test('a rate keeps that part of the matching requests', () {
      final sampling = TraceSampling.rules([KeepWhen.any(rate: 0.1)], random: Random(1));
      final kept = [for (var i = 0; i < 2000; i++) sampling.keeps(_trace(), request)].where((keep) => keep).length;
      expect(kept, inInclusiveRange(150, 250));
    });

    test('the standard rules keep the safety net and the server errors, and say what they keep', () {
      final sampling = TraceSampling.standard(random: Random(1));
      expect(sampling.keeps(_trace(status: 500, node: Node.safetyNet), request), isTrue);
      expect(sampling.keeps(_trace(status: 502), request), isTrue);
      expect(
        '$sampling',
        'TraceSampling(status >= 500, terminal node safety_net, slower than 2000 ms, status >= 400 (10.0 %), '
            'any (1.0 %))',
      );
      final where = KeepWhen.where('GET only', (trace, request) => request.method == HttpMethod.get);
      expect(where.matches(_trace(), request), isTrue);
    });
  });

  group('TracePolicy', () {
    test('the app keeps a 500 after the response, and does not keep a sampled-out 204', () async {
      final store = RingBufferTraceStore();
      final keep = TraceSampling.rules([KeepWhen.status(atLeast: 500), KeepWhen.any(rate: 0)]);
      final ok = _app(TracePolicy(store: store, keep: keep));
      expect((await _send(ok, _get('/products/prd_1', id: 'req_ok'))).status, 204);
      final broken = _app(
        TracePolicy(store: store, keep: keep),
        handler: const _Throws(),
      );
      final failed = await broken.handle(_get('/products/prd_1', id: 'req_500'));
      expect(failed.response.status, 500);
      expect(store.length, 0, reason: 'the store gets the trace after the response');
      await failed.afterResponse?.call();

      expect((await store.find('req_ok')).valueOrNull, isNull);
      final stored = (await store.find('req_500')).valueOrNull!;
      expect((stored.status, stored.data['terminalNode']), (500, 'safety_net'));
    });

    test('with no policy, or with a store that throws, the response is the same', () async {
      expect(const Observability().traces.store, isNull);
      expect((await _send(_app(const TracePolicy.none()), _get('/products/prd_1'))).status, 204);
      final broken = _app(TracePolicy(store: _Broken(), keep: TraceSampling.all()));
      expect((await _send(broken, _get('/products/prd_1'))).status, 204);
    });
  });
}
