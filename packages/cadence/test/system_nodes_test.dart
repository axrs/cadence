import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

Checked<String> readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id());
}

final class NoteHandler extends ActionHandler<String> {
  const NoteHandler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => const Reply.noContent();
}

final routes = <Route<Object?, String>>[
  Route.of(
    const Endpoint<String>(
      name: 'GetNote',
      method: HttpMethod.get,
      path: '/notes/:id',
      incoming: RequestContract<String>(name: 'IncomingGetNote', read: readId),
      authentication: Authentication.none,
      responses: {204: ResponseSpec.empty()},
    ),
    (_) => const NoteHandler(),
  ),
];

/// An interceptor that answers `503` and does not call the next step.
final class Closed implements Interceptor<String> {
  const Closed();

  @override
  Future<RawResponse> intercept(Exchange<String> exchange, Next<String> next) async =>
      const RawResponse(status: 503, headers: Headers.empty());
}

MkApp<String> app({
  SystemPolicy system = const SystemPolicy(),
  RequestLimits limits = const RequestLimits.standard(),
  List<Interceptor<String>> interceptors = const [],
}) => MkApp<String>(
  routes: routes,
  dependencies: 'deps',
  system: system,
  security: SecurityPolicy.strict(limits: limits),
  interceptors: interceptors,
);

/// The nodes of the SYSTEM phase before the route, in the order of the engine.
const beforeRoute = [Node.isServiceAvailable, Node.isUriTooLong, Node.areHeadersTooLarge, Node.isMethodImplemented];

void main() {
  test('a request that passes each SYSTEM node goes on to the handler', () async {
    final res = await app().send(MkRequest.get('/notes/n1'));
    expect(res, hasStatus(204));
    expect(res.trace, haltedAt(Node.toContent));
    expect(
      res.trace,
      visited([
        ...beforeRoute,
        Node.routeMatched,
        Node.isMethodOptions,
        Node.isMethodTrace,
        Node.isMethodAllowed,
        Node.handle,
      ]),
    );
  });

  test('is_service_available: an unavailable service gives 503', () async {
    final system = SystemPolicy(
      isServiceAvailable: () => Fail(Issues.single(const Unavailable(retryAfter: Duration(seconds: 30)))),
    );
    final res = await app(system: system).send(MkRequest.get('/notes/n1'));
    expect(res, hasStatus(503));
    expect(res, hasHeader('retry-after', ['30']));
    expect(res.trace, haltedAt(Node.isServiceAvailable));
    expect(res.trace, visited([Node.isServiceAvailable]));
  });

  test('is_service_available: Retry-After is in whole seconds, and only if the kind has a time', () async {
    Future<MkResponse> unavailable(Duration? retryAfter) => app(
      system: SystemPolicy(isServiceAvailable: () => Fail(Issues.single(Unavailable(retryAfter: retryAfter)))),
    ).send(MkRequest.get('/notes/n1'));
    expect(await unavailable(const Duration(milliseconds: 1500)), hasHeader('retry-after', ['2']));
    expect(await unavailable(Duration.zero), hasHeader('retry-after', ['1']));
    expect((await unavailable(null)).headers.contains('retry-after'), isFalse);
  });

  test('is_uri_too_long: a URI longer than the limit gives 414', () async {
    final res = await app(limits: const RequestLimits.standard(uriLength: 20)).send(
      MkRequest.get('/notes/n1?q=a-long-query-text'),
    );
    expect(res, hasStatus(414));
    expect(res.trace, haltedAt(Node.isUriTooLong));
    expect(res.trace, visited([Node.isServiceAvailable, Node.isUriTooLong]));
  });

  test('are_headers_too_large: headers larger than the limit give 431', () async {
    final res = await app(limits: const RequestLimits.standard(headerBytes: 20)).send(
      MkRequest.get('/notes/n1').header('x-note', 'a header that is too long'),
    );
    expect(res, hasStatus(431));
    expect(res.trace, haltedAt(Node.areHeadersTooLarge));
    expect(res.trace, visited([Node.isServiceAvailable, Node.isUriTooLong, Node.areHeadersTooLarge]));
  });

  test('is_method_implemented: a method that the server does not know gives 501', () async {
    final res = await app().send(MkRequest(const HttpMethod('BREW'), '/notes/n1'));
    expect(res, hasStatus(501));
    expect(res.trace, haltedAt(Node.isMethodImplemented));
    expect(res.trace, visited(beforeRoute));
  });

  test('route_matched: a path with no route gives 404', () async {
    final res = await app().send(MkRequest.get('/orders/1'));
    expect(res, hasStatus(404));
    expect(res.trace, haltedAt(Node.routeMatched));
    expect(res.trace, visited([...beforeRoute, Node.routeMatched]));
  });

  test('is_method_options: OPTIONS gives 204 with Allow', () async {
    final res = await app().send(MkRequest(HttpMethod.options, '/notes/n1'));
    expect(res, allOf(hasStatus(204), hasHeader('allow', ['GET, HEAD, OPTIONS'])));
    expect(res.trace, haltedAt(Node.isMethodOptions));
    expect(res.trace, visited([...beforeRoute, Node.routeMatched, Node.isMethodOptions]));
  });

  test('is_method_trace: TRACE gives 405 when the app does not allow it', () async {
    final res = await app().send(MkRequest(HttpMethod.trace, '/notes/n1'));
    expect(res, hasStatus(405));
    expect(res.trace, haltedAt(Node.isMethodTrace));
    expect(res.trace, visited([...beforeRoute, Node.routeMatched, Node.isMethodOptions, Node.isMethodTrace]));
  });

  test('is_method_allowed: a method that the path does not accept gives 405 with Allow', () async {
    final res = await app().send(MkRequest(HttpMethod.delete, '/notes/n1'));
    expect(res, allOf(hasStatus(405), hasHeader('allow', ['GET, HEAD, OPTIONS'])));
    expect(res.trace, haltedAt(Node.isMethodAllowed));
    expect(
      res.trace,
      visited([...beforeRoute, Node.routeMatched, Node.isMethodOptions, Node.isMethodTrace, Node.isMethodAllowed]),
    );
  });

  test('intercepted: an interceptor that answers without the next step ends the request', () async {
    final res = await app(interceptors: const [Closed()]).send(MkRequest.get('/notes/n1'));
    expect(res, hasStatus(503));
    expect(res.trace, haltedAt(Node.intercepted));
    expect(res.trace, visited([...beforeRoute, Node.routeMatched, Node.isMethodAllowed, Node.intercepted]));
  });
}
