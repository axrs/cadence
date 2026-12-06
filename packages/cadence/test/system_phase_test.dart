import 'dart:convert' hide JsonCodec;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_handler.dart';

Checked<String> readNothing(RequestReader r) => r.build(() => '');

const incoming = RequestContract<String>(name: 'Incoming', read: readNothing);

final routes = [
  Route<Object?, String>.of(
    const Endpoint<String>(
      name: 'GetProduct',
      method: HttpMethod.get,
      path: '/products/:productId',
      incoming: incoming,
      authentication: .none,
      responses: {},
    ),
    (deps) => const FakeHandler(),
  ),
];

App<String, String> app([
  SystemPolicy system = const SystemPolicy(),
  RequestLimits limits = const RequestLimits.standard(),
]) => App.build<String, String>(
  routes: routes,
  root: 'root',
  system: system,
  security: SecurityPolicy.strict(limits: limits),
).valueOrNull!;

RawRequest get(String uri, {Headers headers = const Headers.empty(), HttpMethod method = HttpMethod.get}) => RawRequest(
  method: method,
  uri: Uri.parse(uri),
  headers: headers,
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test', traceId: 'trace_1'),
);

/// The visited nodes of [trace], each with its answer, for example `is_uri_too_long:no`.
List<String> visited(DecisionTrace trace) => [
  for (final step in trace.steps)
    if (step case NodeVisited(:final node, :final answer)) '${node.wireName}:${answer.name}',
];

List<Object?> codesOf(RawResponse response) => [
  for (final issue in (jsonDecode(utf8.decode(response.body.bytes!)) as Map)['issues'] as List) (issue as Map)['code'],
];

/// Each node that a request visits when it passes each phase, with its answer.
const passedNodes = [
  'is_service_available:yes',
  'is_uri_too_long:no',
  'are_headers_too_large:no',
  'is_method_implemented:yes',
  'route_matched:yes',
  'is_method_options:no',
  'is_method_trace:no',
  'is_method_allowed:yes',
  'is_authorized:skipped',
  'is_content_too_large:no',
  'is_content_type_accepted:skipped',
  'from_content:pass',
  'is_precondition_required:skipped',
  'is_forbidden:pass',
  'is_paid:pass',
  'has_accept:no',
  'accept_matches:skipped',
  'has_accept_language:no',
  'check_idempotency:skipped',
  'handle:pass',
  'is_done:yes',
  'see_other:no',
  'has_multiple_choices:no',
  'to_content:pass',
];

void main() {
  test('a request that passes the SYSTEM phase visits each node, then the route', () async {
    final handled = await app().handle(get('/products/prd_1'));
    expect(handled.response.status, 204);
    expect(visited(handled.trace), passedNodes);
    expect((handled.trace.terminalNode, handled.trace.status), (Node.toContent, 204));
  });

  test('the trace has the request id and the trace id', () async {
    final handled = await app().handle(get('/products/prd_1'));
    expect((handled.trace.requestId, handled.trace.traceId), ('req_1', 'trace_1'));
  });

  group('is_service_available', () {
    test('a Fail gives 503 with its issues, and the trace halts at the node', () async {
      final system = SystemPolicy(
        isServiceAvailable: () => Fail(Issues.single(const Unavailable(retryAfter: Duration(seconds: 30)))),
      );
      final handled = await app(system).handle(get('/products/prd_1'));
      expect(handled.response.status, 503);
      expect(codesOf(handled.response), ['cadence.unavailable']);
      expect(handled.trace.terminalNode, Node.isServiceAvailable);
      expect(visited(handled.trace), ['is_service_available:no']);
    });

    test('a Fail with a kind of another status still gives 503', () async {
      final system = SystemPolicy(isServiceAvailable: () => Fail(Issues.single(const Conflict())));
      expect((await app(system).handle(get('/products/prd_1'))).response.status, 503);
    });

    test('a Pass continues', () async {
      final system = SystemPolicy(isServiceAvailable: () => Checked.ok);
      expect((await app(system).handle(get('/products/prd_1'))).response.status, 204);
    });

    test('a check that throws gives a 500 with only cadence.internal, at the safety net', () async {
      final system = SystemPolicy(isServiceAvailable: () => throw StateError('the flag store is down'));
      final handled = await app(system).handle(get('/products/prd_1'));
      expect(handled.response.status, 500);
      expect(codesOf(handled.response), ['cadence.internal']);
      expect(handled.trace.terminalNode, Node.safetyNet);
      expect(visited(handled.trace), ['safety_net:fail']);
    });
  });

  group('is_uri_too_long', () {
    final limited = app(const SystemPolicy(), const RequestLimits.standard(uriLength: 20));

    test('a path and a query at the limit pass', () async {
      // `/products/1?a=123456` has 20 characters.
      expect((await limited.handle(get('/products/1?a=123456'))).response.status, 204);
    });

    test('a path and a query longer than the limit give 414', () async {
      final handled = await limited.handle(get('/products/1?a=1234567'));
      expect(handled.response.status, 414);
      expect(codesOf(handled.response), ['cadence.too_large']);
      expect(handled.trace.terminalNode, Node.isUriTooLong);
      expect(visited(handled.trace), ['is_service_available:yes', 'is_uri_too_long:yes']);
    });

    test('the limit counts the encoded form of the path', () async {
      // `é` is `%C3%A9`: six characters.
      expect((await limited.handle(get('/products/ééé'))).response.status, 414);
    });
  });

  group('are_headers_too_large', () {
    final limited = app(const SystemPolicy(), const RequestLimits.standard(headerBytes: 20));

    test('headers larger than the limit give 431', () async {
      // `x-a: 1234567890123` is 4 + 13 + 4 = 20 bytes on the wire, and one more is too large.
      expect(
        (await limited.handle(get('/products/1', headers: Headers.of({'x-a': '1234567890123'})))).response.status,
        204,
      );
      final handled = await limited.handle(get('/products/1', headers: Headers.of({'x-a': '12345678901234'})));
      expect(handled.response.status, 431);
      expect(codesOf(handled.response), ['cadence.too_large']);
      expect(handled.trace.terminalNode, Node.areHeadersTooLarge);
      expect(visited(handled.trace), ['is_service_available:yes', 'is_uri_too_long:no', 'are_headers_too_large:yes']);
    });
  });

  test('a path with no route gives 404 at route_matched', () async {
    final handled = await app().handle(get('/orders/1'));
    expect(handled.response.status, 404);
    expect(handled.trace.terminalNode, Node.routeMatched);
    expect(visited(handled.trace).last, 'route_matched:no');
  });

  group('is_method_implemented', () {
    test('a method that the server does not know gives 501, before the route', () async {
      final handled = await app().handle(get('/orders/1', method: const HttpMethod('PROPFIND')));
      expect(handled.response.status, 501);
      expect(codesOf(handled.response), ['cadence.not_implemented']);
      expect(handled.trace.terminalNode, Node.isMethodImplemented);
      expect(visited(handled.trace).last, 'is_method_implemented:no');
    });

    test('an app can know fewer methods', () async {
      const system = SystemPolicy(knownMethods: {HttpMethod.get, HttpMethod.head});
      expect((await app(system).handle(get('/products/1', method: HttpMethod.delete))).response.status, 501);
      expect((await app(system).handle(get('/products/1'))).response.status, 204);
      expect((await app(system).handle(get('/products/1'))).trace.terminalNode, Node.toContent);
    });
  });

  group('is_method_allowed', () {
    test('a method that the path does not accept gives 405 with Allow', () async {
      final handled = await app().handle(get('/products/prd_1', method: HttpMethod.delete));
      expect(handled.response.status, 405);
      expect(handled.response.headers.first('allow'), 'GET, HEAD, OPTIONS');
      final problem = jsonDecode(utf8.decode(handled.response.body.bytes!)) as Map;
      expect(((problem['issues'] as List).single as Map)['params'], {
        'method': 'DELETE',
        'allowed': ['GET', 'HEAD', 'OPTIONS'],
      });
      expect(handled.trace.terminalNode, Node.isMethodAllowed);
      expect(visited(handled.trace).last, 'is_method_allowed:no');
    });
  });

  group('is_method_options', () {
    test('OPTIONS gives 204 with Allow and no body', () async {
      final handled = await app().handle(get('/products/prd_1', method: HttpMethod.options));
      expect((handled.response.status, handled.response.body.length), (204, 0));
      expect(handled.response.headers.first('allow'), 'GET, HEAD, OPTIONS');
      expect(handled.trace.terminalNode, Node.isMethodOptions);
    });

    test('OPTIONS for a path with no route gives 404', () async {
      expect((await app().handle(get('/orders', method: HttpMethod.options))).response.status, 404);
    });
  });

  group('is_method_trace', () {
    test('TRACE gives 405 by default', () async {
      final handled = await app().handle(get('/products/prd_1', method: HttpMethod.trace));
      expect(handled.response.status, 405);
      expect(handled.response.headers.first('allow'), 'GET, HEAD, OPTIONS');
      expect(handled.trace.terminalNode, Node.isMethodTrace);
      expect(visited(handled.trace).last, 'is_method_trace:yes');
    });

    test('with allowTrace, TRACE goes on to is_method_allowed', () async {
      final handled = await app(const SystemPolicy(allowTrace: true)).handle(
        get('/products/prd_1', method: HttpMethod.trace),
      );
      expect(handled.response.status, 405);
      expect(handled.trace.terminalNode, Node.isMethodAllowed);
    });
  });

  test('the defaults are 8 KB for the URI and 16 KB for the headers', () {
    const system = SystemPolicy();
    const limits = RequestLimits.standard();
    expect((limits.uriLength, limits.headerBytes, system.isServiceAvailable), (8192, 16384, null));
    expect((system.knownMethods.length, system.allowTrace), (9, false));
    expect(system.knownMethods, isNot(contains(HttpMethod.connect)));
  });
}
