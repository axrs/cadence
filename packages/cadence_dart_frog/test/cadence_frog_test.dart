import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart' as cadence;
import 'package:cadence_contract/cadence_contract.dart' hide HttpMethod;
import 'package:cadence_contract/cadence_contract.dart' as contract show HttpMethod;
import 'package:cadence_dart_frog/cadence_dart_frog.dart';
import 'package:dart_frog/dart_frog.dart';
import 'package:test/test.dart';

Checked<String> _readId(RequestReader r) {
  final id = r.path('productId', const TextRule());
  return r.build(() => id.value);
}

/// Answers the name of its endpoint and the id.
final class _Named extends cadence.ActionHandler<String> {
  const _Named();

  @override
  Future<cadence.Reply> handle(String incoming, cadence.RequestContext ctx) async => cadence.Reply.ok(
    cadence.RawPayload(
      cadence.EncodedBody.bytes(
        utf8.encode(jsonEncode({'endpoint': ctx.endpoint.name, 'id': incoming})),
        contentType: 'application/json',
      ),
    ),
  );
}

const _v1 = ApiVersion.major(1);
const _v2 = ApiVersion.major(2);

cadence.Route<String, Object?> _route(String name, contract.HttpMethod method, {Versions versions = .all}) =>
    cadence.Route<String, Object?>.of(
      Endpoint<String>(
        name: name,
        method: method,
        path: '/products/:productId',
        incoming: const RequestContract<String>(name: 'IncomingId', read: _readId),
        authentication: .none,
        responses: const {},
        versions: versions,
      ),
      (_) => const _Named(),
    );

final _getV1 = _route(
  'GetProductV1',
  contract.HttpMethod.get,
  versions: const Versions.range(from: _v1, until: _v2),
);
final _get = _route('GetProduct', contract.HttpMethod.get, versions: const Versions.from(_v2));
final _delete = _route('DeleteProduct', contract.HttpMethod.delete);

/// Keeps the source of each request that gets to a route.
final class _Spy implements cadence.Interceptor<Object?> {
  final sources = <String>[];

  @override
  Future<cadence.RawResponse> intercept(cadence.Exchange<Object?> exchange, cadence.Next<Object?> next) {
    sources.add(exchange.request.meta.source);
    return next(exchange);
  }
}

void main() {
  late HttpServer server;
  late HttpClient client;
  late _Spy spy;

  Future<void> start(Map<HttpMethod, List<cadence.Route<Object?, Object?>>> routes) async {
    spy = _Spy();
    Future<Response> onRequest(RequestContext context) => cadenceFrog(
      context,
      routes: routes,
      pathParameters: {'productId': context.request.uri.pathSegments.last},
    );
    final handler = onRequest.use(
      cadenceProvider(
        () => cadence.App.build<Object?, Object?>(
          routes: [_getV1, _get, _delete],
          versions: cadence.VersionPolicy(
            scheme: .major,
            versions: [
              cadence.VersionInfo(_v1, released: DateTime.utc(2026)),
              cadence.VersionInfo(_v2, released: DateTime.utc(2026, 6)),
            ],
          ),
          root: null,
          work: const cadence.UnitOfWork.none(reason: 'a test of cadenceFrog'),
          interceptors: [spy],
          observability: cadence.Observability(logs: cadence.LogPolicy.json(write: (_) {}, summary: false)),
        ),
      ),
    );
    server = await serve(handler, InternetAddress.loopbackIPv4, 0);
    client = HttpClient();
  }

  tearDown(() async {
    client.close(force: true);
    await server.close(force: true);
  });

  Future<(HttpClientResponse, String)> send(String method, String path, {String version = '2'}) async {
    final request = await client.open(method, '127.0.0.1', server.port, path);
    request.headers.set('api-version', version);
    final response = await request.close();
    return (response, await utf8.decodeStream(response));
  }

  test('a file route serves its routes, with the source dart_frog', () async {
    await start({
      .get: [_get],
    });
    final (response, body) = await send('GET', '/products/prd_1');
    expect(response.statusCode, 200);
    expect(jsonDecode(body), {'endpoint': 'GetProduct', 'id': 'prd_1'});
    expect(spy.sources, [dartFrogSource]);
  });

  test('a method that the file route does not list gets 405 with Allow, also if the app has a route for it', () async {
    await start({
      .get: [_get],
    });
    final (response, body) = await send('DELETE', '/products/prd_1');
    expect(response.statusCode, 405);
    expect(response.headers.value('allow'), 'GET, HEAD, OPTIONS');
    expect(jsonDecode(body), containsPair('status', 405));
    expect(spy.sources, isEmpty);
  });

  group('one file route with two versions of GetProduct', () {
    setUp(
      () => start({
        .get: [_getV1, _get],
      }),
    );

    test('serves the latest version with no version', () async {
      final (two, twoBody) = await send('GET', '/products/prd_1');
      expect((two.statusCode, two.headers.value('api-version')), (200, '2'));
      expect(jsonDecode(twoBody), {'endpoint': 'GetProduct', 'id': 'prd_1'});
    });

    test('serves the version that the request asks for, and varies by the version', () async {
      final (one, oneBody) = await send('GET', '/products/prd_1', version: '1');
      expect((one.statusCode, one.headers.value('api-version')), (200, '1'));
      expect(jsonDecode(oneBody), {'endpoint': 'GetProductV1', 'id': 'prd_1'});
      expect(one.headers['vary'], contains(contains('api-version')));
    });

    test('gives 400 to an unknown version', () async {
      final (unknown, unknownBody) = await send('GET', '/products/prd_1', version: '3');
      expect(unknown.statusCode, 400);
      expect(jsonDecode(unknownBody), containsPair('status', 400));
    });

    test('the engine sees each request from dart_frog', () async {
      await send('GET', '/products/prd_1');
      await send('GET', '/products/prd_1', version: '1');
      expect(spy.sources, [dartFrogSource, dartFrogSource]);
    });
  });

  test('a file route with one version of a route gives 404 to a request of another version', () async {
    await start({
      .get: [_get],
    });
    final (response, body) = await send('GET', '/products/prd_1', version: '1');
    expect(response.statusCode, 404);
    expect(jsonDecode(body), containsPair('status', 404));
  });

  test('a route that the app does not have, or under the wrong method, gives 500 with no detail', () async {
    await start({
      .get: [_route('Missing', contract.HttpMethod.get)],
      .post: [_delete],
    });
    final answers = [await send('GET', '/products/prd_1'), await send('GET', '/products/prd_1')];
    expect(answers.map((answer) => answer.$1.statusCode), [500, 500]);
    expect(
      answers.map((answer) => jsonDecode(answer.$2)),
      everyElement({'type': 'about:blank', 'title': 'Internal Server Error', 'status': 500}),
    );
    expect(spy.sources, isEmpty);
  });
}
