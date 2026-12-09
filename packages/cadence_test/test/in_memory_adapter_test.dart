import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/purge_app.dart';

/// Keeps each request that the app got, and answers `204`.
final class Recorder implements Interceptor<Object?> {
  final List<RawRequest> requests = [];
  final List<String> bodies = [];

  @override
  Future<RawResponse> intercept(Exchange<Object?> exchange, Next<Object?> next) async {
    requests.add(exchange.request);
    bodies.add(utf8.decode((await exchange.request.body.bytes(limit: 1024)).valueOrNull!));
    return const RawResponse(status: 204, headers: Headers.empty());
  }
}

App<Object?, Object?> recordingApp(Recorder recorder) => App.build<Object?, Object?>(
  routes: [
    for (final method in [HttpMethod.get, HttpMethod.post]) route(method),
  ],
  root: null,
  work: const UnitOfWork.none(reason: 'a test of the adapter'),
  // The interceptor answers each request, so the declarations of the routes do not matter here.
  idempotency: const IdempotencyKeys(policy: IdempotencyPolicy(requireDeclaration: false)),
  interceptors: [recorder],
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
).valueOrNull!;

Checked<Object?> readNothing(RequestReader r) => r.build(() => null);

Route<Object?, Object?> route(HttpMethod method) => Route.of(
  Endpoint<Object?>(
    name: 'Example${method.value}',
    method: method,
    path: '/a',
    incoming: RequestContract<Object?>(name: 'IncomingExample${method.value}', read: readNothing),
    authentication: .none,
    responses: const {},
  ),
  (_) => throw StateError('The recorder answers each request.'),
);

RawRequest raw(MkRequest request) => request.toRaw().valueOrNull!;

/// Builds an app with the route of a purge, whose handler and effect write to [log].
App<Object?, Object?> _purgeApp(List<String> log) => App.build<Object?, Object?>(
  routes: [Route<Object?, Object?>.of(purgeRoute.endpoint, (_) => PurgeHandler(log))],
  root: log,
  work: const UnitOfWork.none(reason: 'a test of the adapter'),
  effects: EffectHandling(
    registry: EffectRegistry<Object?>([
      EffectRoute.afterCommit<Purged, Object?>(
        handle: (effect, ctx, _) => purgeEffects.routes.single.handle(effect, ctx, log),
      ),
    ]),
  ),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
).valueOrNull!;

void main() {
  runAdapterConformance('InMemoryAdapter', InMemoryAdapter.new);

  group('InMemoryAdapter', () {
    late Recorder recorder;
    late InMemoryAdapter adapter;
    setUp(() async {
      recorder = Recorder();
      adapter = InMemoryAdapter();
      await adapter.start(recordingApp(recorder));
    });

    test('gives each request a new id and the source memory', () async {
      await adapter.send(raw(MkRequest.get('/a')));
      await adapter.send(raw(MkRequest.get('/a')));
      expect(recorder.requests.map((request) => (request.meta.requestId, request.meta.source)), [
        ('mem_1', 'memory'),
        ('mem_2', 'memory'),
      ]);
    });

    test('gives the body as a stream with the declared length', () async {
      final request = raw(MkRequest(HttpMethod.post, '/a').contentType('text/plain').raw(utf8.encode('hello')));
      await adapter.send(request);
      expect(recorder.requests.single.body, isNot(same(request.body)));
      expect((recorder.requests.single.body.contentLength, recorder.bodies.single), (5, 'hello'));
    });

    test('keeps the method, the uri, the headers and the principal', () async {
      final request = raw(
        MkRequest.get('/a?q=1').header('x-repeat', 'one').header('x-repeat', 'two'),
      ).copyWith(principal: const Principal(subject: 'usr_1'));
      await adapter.send(request);
      final got = recorder.requests.single;
      expect((got.method, got.uri, got.principal?.subject), (HttpMethod.get, Uri.parse('/a?q=1'), 'usr_1'));
      expect(got.headers.values('x-repeat'), ['one', 'two']);
    });

    test('keeps the result and the trace of each request in handled', () async {
      final response = await adapter.send(raw(MkRequest.get('/a')));
      expect(adapter.handled.single.response, same(response));
      expect(adapter.handled.single.trace.requestId, 'mem_1');
      expect(adapter.transportHeaders, isEmpty);
    });

    test('gives the response first, then does the after-response work in a later event', () async {
      final log = <String>[];
      final effects = InMemoryAdapter();
      await effects.start(_purgeApp(log));
      final response = await effects.send(raw(MkRequest.get('/purge/home')));
      expect(response.status, 204);
      expect(log, ['handle home']);
      await effects.stop();
      expect(log, ['handle home', 'purge home']);
    });

    test('fails the test if send comes after stop', () async {
      await adapter.stop();
      expect(() => adapter.send(raw(MkRequest.get('/a'))), throwsA(isA<TestFailure>()));
    });
  });
}
