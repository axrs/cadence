import 'dart:convert' hide JsonCodec;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_handler.dart';

Checked<String> readNothing(RequestReader r) => r.build(() => '');

const incoming = RequestContract<String>(name: 'Incoming', read: readNothing);

Route<Object?, String> route(String name, HttpMethod method, String path) => Route.of(
  Endpoint<String>(
    name: name,
    method: method,
    path: path,
    incoming: incoming,
    authentication: .none,
    idempotency: method == HttpMethod.post ? const Idempotency.notApplicable(reason: 'a test') : .none,
    responses: const {},
  ),
  (deps) => FakeHandler(name),
);

final shop = [
  route('GetProduct', HttpMethod.get, '/products/:productId'),
  route('CreateProduct', HttpMethod.post, '/products'),
];

App<String, String> app() => App.build<String, String>(
  routes: shop,
  root: 'root',
  work: const UnitOfWork.none(reason: 'no store'),
).valueOrNull!;

RawRequest request(HttpMethod method, Uri uri, {String? accept}) => RawRequest(
  method: method,
  uri: uri,
  headers: accept == null ? const Headers.empty() : Headers.of({'accept': accept}),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

RawRequest get(String path, {String? accept}) => request(HttpMethod.get, Uri.parse(path), accept: accept);

Map<String, Object?> problemOf(RawResponse response) =>
    jsonDecode(utf8.decode(response.body.bytes!)) as Map<String, Object?>;

/// A `Uri` that throws when the app reads it. It makes an exception inside `App.call`.
final class ThrowingUri implements Uri {
  @override
  Object? noSuchMethod(Invocation invocation) => throw StateError('the uri is broken');
}

/// The codes of the issues of the [problem].
Iterable<Object?> codesOf(Map<String, Object?> problem) =>
    (problem['issues']! as List<Object?>).map((issue) => (issue! as Map<String, Object?>)['code']);

void main() {
  group('build', () {
    test('gives the app with the root, the routes and JSON as the default codec', () {
      final built = app();
      expect(built.root, 'root');
      expect(built.routes.map((r) => r.endpoint.name), ['GetProduct', 'CreateProduct']);
      expect(built.codecs.fallback, isA<JsonCodec>());
      expect(built.warnings, isEmpty);
      expect(built.toString(), 'App(2 routes)');
    });

    test('a build with three problems gives all three in one Fail', () {
      final result = App.build<String, String>(
        routes: [
          route('GetProduct', HttpMethod.get, '/products/:productId'),
          route('GetById', HttpMethod.get, '/products/:id'),
          route('GetProduct', HttpMethod.post, '/products'),
          route('ListOrders', HttpMethod.get, 'orders'),
        ],
        root: 'root',
      );
      expect(
        result.issuesOrNull!.errors.map((issue) => (issue.hint! as Because).reason),
        [
          'GetById: the route GetProduct has the same method and path.',
          'GetProduct: the route GET /products/{productId} has the same name.',
          'ListOrders: The template must start with "/".',
        ],
      );
    });

    test('a SimpleApp is an App with one type, and build finds the types', () {
      final Checked<SimpleApp<String>> result = App.build(
        routes: shop,
        root: 'root',
        work: const UnitOfWork.none(reason: 'the test has no transaction'),
      );
      final built = result.valueOrNull!;
      expect(built, isA<App<String, String>>());
      expect(built.warnings, isEmpty);
    });

    test('uses the codecs of the app', () {
      final codecs = CodecRegistry(const [FormCodec(), JsonCodec()], fallback: const JsonCodec());
      final built = App.build<String, String>(routes: shop, root: 'root', codecs: codecs).valueOrNull!;
      expect(built.codecs, same(codecs));
    });
  });

  group('call', () {
    test('a path with no route gives a 404 problem', () async {
      final response = await app().call(get('/orders/1'));
      expect((response.status, response.body.contentType), (404, 'application/problem+json'));
      final problem = problemOf(response);
      expect((problem['status'], problem['requestId']), (404, 'req_1'));
      expect(codesOf(problem), ['cadence.not_found']);
    });

    for (final method in [HttpMethod.get, HttpMethod.head]) {
      test('a route that accepts the method ${method.value} runs its handler', () async {
        final response = await app().call(request(method, Uri.parse('/products/prd_1')));
        expect((response.status, response.body.length), (204, 0));
      });
    }

    test('the query does not change the match, and unicode paths match', () async {
      expect((await app().call(get('/products/caf%C3%A9?include=price'))).status, 204);
      expect((await app().call(get('/products/café'))).status, 204);
    });

    test('an exception gives a 500 problem with only cadence.internal, and call does not throw', () async {
      final response = await app().call(request(HttpMethod.get, ThrowingUri()));
      expect(response.status, 500);
      expect(codesOf(problemOf(response)), ['cadence.internal']);
      expect(problemOf(response)['requestId'], 'req_1');
    });

    test('the problem of an exception does not show the exception', () async {
      final response = await app().call(request(HttpMethod.get, ThrowingUri()));
      expect(jsonEncode(problemOf(response)), isNot(contains('the uri is broken')));
    });
  });
}
