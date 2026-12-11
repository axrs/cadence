import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_relic/cadence_relic.dart';
import 'package:relic/relic.dart' as relic;
import 'package:test/test.dart';

Checked<String> _readId(RequestReader r) {
  final id = r.path('productId', const TextRule());
  return r.build(() => id.value);
}

/// Answers the product as JSON, with two cookies.
final class _GetProduct extends ActionHandler<String> {
  const _GetProduct();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => Reply.ok(
    RawPayload(EncodedBody.bytes(utf8.encode(jsonEncode({'id': incoming})), contentType: 'application/json')),
    headers: const Headers.empty().add('set-cookie', 'a=1').add('set-cookie', 'b=2'),
  );
}

App<Object?, Object?> _shop() => App.build<Object?, Object?>(
  routes: [
    Route<String, Object?>.of(
      const Endpoint<String>.get(
        '/products/:productId',
        name: 'GetProduct',
        incoming: RequestContract<String>(name: 'IncomingGetProduct', read: _readId),
        authentication: .none,
        responses: {},
      ),
      (_) => const _GetProduct(),
    ),
  ],
  root: null,
  work: const UnitOfWork.none(reason: 'a test of the relic adapter'),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
).valueOrNull!;

/// Serves [handler] with relic on a free port, and stops the server after the test.
Future<Uri> _serve(relic.Handler handler) async {
  final server = await (relic.RelicApp()..fallback = handler).serve(port: 0);
  addTearDown(server.close);
  return Uri.parse('http://localhost:${server.port}');
}

/// Sends a request, and gives the response and its text.
Future<(HttpClientResponse, String)> _send(
  String method,
  Uri url, {
  Map<String, List<String>> headers = const {},
  String? body,
}) async {
  final client = HttpClient();
  addTearDown(() => client.close(force: true));
  final request = await client.openUrl(method, url);
  for (final MapEntry(:key, :value) in headers.entries) {
    for (final one in value) {
      request.headers.add(key, one);
    }
  }
  if (body != null) {
    final bytes = utf8.encode(body);
    request
      ..contentLength = bytes.length
      ..add(bytes);
  }
  final response = await request.close();
  return (response, await utf8.decodeStream(response));
}

void main() {
  group('relic over real HTTP', () {
    late Uri server;
    setUp(() async => server = await _serve(toRelic(_shop())));

    test('serves GetProduct, with the content type and each cookie', () async {
      final (response, text) = await _send('GET', server.resolve('/products/prd_1'));
      expect(response.statusCode, 200);
      expect(response.headers.contentType?.mimeType, 'application/json');
      expect(response.headers['set-cookie'], ['a=1', 'b=2']);
      expect(jsonDecode(text), {'id': 'prd_1'});
    });

    test('gives the problem of the app for a path with no route', () async {
      final (missing, problem) = await _send('GET', server.resolve('/nothing'));
      expect(missing.statusCode, 404);
      expect(missing.headers.contentType?.mimeType, 'application/problem+json');
      expect(jsonDecode(problem), containsPair('status', 404));
    });
  });

  group('fromRelic of a POST', () {
    late RawRequest raw;
    late String body;
    setUp(() async {
      final seen = Completer<(RawRequest, String)>();
      final server = await _serve((request) async {
        final raw = fromRelic(request);
        seen.complete((raw, await utf8.decodeStream(raw.body.read())));
        return relic.Response(204);
      });
      await _send(
        'POST',
        server.resolve('/orders?page=2'),
        headers: {
          'x-tag': ['a', 'b'],
          'content-type': ['application/json'],
        },
        body: '{"sku": "a"}',
      );
      (raw, body) = await seen.future;
    });

    test('keeps the method and the URL', () {
      expect(raw.method, HttpMethod.post);
      expect((raw.uri.path, raw.uri.query), ('/orders', 'page=2'));
    });

    test('keeps each header value', () {
      expect(raw.headers.values('x-tag').join(','), allOf(contains('a'), contains('b')));
      expect(raw.headers.first('content-type'), 'application/json');
    });

    test('keeps the body and its length', () {
      expect((body, raw.body.contentLength), ('{"sku": "a"}', 12));
    });

    test('gives the source, the request id, the client and the raw request', () {
      expect(raw.meta.source, relicSource);
      expect(raw.meta.requestId, matches(RegExp(r'^req_[0-9a-f]{24}$')));
      expect(raw.meta.clientIp, isNotNull);
      expect(raw.meta.raw, isA<relic.Request>());
    });
  });

  group('mountCadence under /api beside a static file at /', () {
    late Uri url;
    setUp(() async {
      final dir = await Directory.systemTemp.createTemp('cadence_relic_');
      addTearDown(() => dir.delete(recursive: true));
      final index = File('${dir.path}/index.html')..writeAsStringSync('<h1>shop</h1>');
      final relicApp = relic.RelicApp()
        ..mountCadence('/api/', _shop())
        ..get('/', relic.StaticHandler.file(index, cacheControl: (_, _) => null).call);
      final server = await relicApp.serve(port: 0);
      addTearDown(server.close);
      url = Uri.parse('http://localhost:${server.port}');
    });

    test('serves the app under the mount', () async {
      final (product, body) = await _send('GET', url.resolve('/api/products/prd_1'));
      expect(product.statusCode, 200);
      expect(jsonDecode(body), {'id': 'prd_1'});
    });

    test('serves the static file at /', () async {
      final (page, html) = await _send('GET', url.resolve('/'));
      expect((page.statusCode, html), (200, '<h1>shop</h1>'));
    });

    test('gives the 404 of the app under the mount', () async {
      final (missing, _) = await _send('GET', url.resolve('/api/nothing'));
      expect(missing.headers.contentType?.mimeType, 'application/problem+json');
      expect(missing.statusCode, 404);
    });

    test('gives the 405 of the app under the mount', () async {
      final (refused, _) = await _send('DELETE', url.resolve('/api/products/prd_1'));
      expect(refused.statusCode, 405);
      expect(refused.headers.value('allow'), contains('GET'));
    });

    test('does not send a path outside the mount to the app', () async {
      final (outside, _) = await _send('GET', url.resolve('/products/prd_1'));
      expect(outside.statusCode, 404);
      expect(outside.headers.contentType?.mimeType, isNot('application/problem+json'));
    });
  });

  test('ClientIp decides the client address and HTTPS, and the default trusts no header', () async {
    final seen = <RawRequest>[];
    Future<Uri> serveWith(ClientIp clientIp) => _serve((request) {
      seen.add(fromRelic(request, clientIp: clientIp));
      return relic.Response(204);
    });
    const proxied = {
      'x-forwarded-for': ['203.0.113.7'],
      'x-forwarded-proto': ['https'],
      'x-forwarded-host': ['evil.example'],
    };
    await _send('GET', (await serveWith(const ClientIp.fromForwarded(trustedHops: 1))).resolve('/a'), headers: proxied);
    await _send('GET', (await serveWith(const ClientIp.socket())).resolve('/a'), headers: proxied);
    final [trusted, socket] = seen;
    expect((trusted.meta.clientIp, trusted.uri.scheme), ('203.0.113.7', 'https'));
    expect(socket.meta.clientIp, isNot('203.0.113.7'));
    expect((socket.uri.scheme, socket.uri.host), ('http', 'localhost'));
    expect(trusted.uri.host, 'localhost');
  });

  test('a response gets HSTS behind a trusted proxy that ends TLS, and not with ClientIp.socket', () async {
    const proxied = {
      'x-forwarded-proto': ['https'],
      'host': ['shop.example'],
    };
    final trusted = await _serve(toRelic(_shop(), clientIp: const ClientIp.fromForwarded(trustedHops: 1)));
    final (secure, _) = await _send('GET', trusted.resolve('/products/prd_1'), headers: proxied);
    expect(secure.headers.value('strict-transport-security'), 'max-age=31536000; includeSubDomains');
    final plain = await _serve(toRelic(_shop()));
    final (open, _) = await _send('GET', plain.resolve('/products/prd_1'), headers: proxied);
    expect(open.headers.value('strict-transport-security'), isNull);
  });

  group('toRelicResponse', () {
    test('gives the body type to relic, drops the content length, and keeps the content encoding', () async {
      final response = toRelicResponse(
        RawResponse(
          status: 200,
          headers: const Headers.empty().add('Content-Type', 'text/other').add('content-length', '99'),
          body: const EncodedBody.bytes([1, 2, 3], contentType: 'text/plain; charset=utf-8', contentEncoding: 'gzip'),
        ),
      );
      expect(response.statusCode, 200);
      expect(response.body.bodyType?.toHeaderValue(), 'text/other');
      expect(response.body.bytes, Uint8List.fromList([1, 2, 3]));
      expect(response.headers.toMap(), {
        'content-encoding': ['gzip'],
      });
    });

    test('keeps a stream body and its length, and drops a content type that is not correct', () async {
      final response = toRelicResponse(
        RawResponse(
          status: 200,
          body: EncodedBody.stream(Stream.value(const [7, 8]), length: 2, contentType: 'not a type'),
        ),
      );
      expect(response.body.contentLength, 2);
      expect(response.body.bodyType, isNull);
      expect(await response.body.read().expand((chunk) => chunk).toList(), [7, 8]);
    });

    test('keeps the charset and the parameters that the content type has, and adds no charset', () {
      String? typeOf(String contentType) => toRelicResponse(
        RawResponse(status: 200, body: EncodedBody.bytes(const [1], contentType: contentType)),
      ).body.bodyType?.toHeaderValue();
      expect(typeOf('text/csv'), 'text/csv');
      expect(typeOf('application/json; charset=utf-8'), 'application/json; charset=utf-8');
      expect(typeOf('multipart/mixed; boundary=b1'), 'multipart/mixed; boundary=b1');
      expect(typeOf('text/csv; charset=windows-1252'), 'text/csv; charset=windows-1252');
    });

    test('gives an empty body to an empty response', () {
      final response = toRelicResponse(const RawResponse(status: 204));
      expect((response.statusCode, response.body.contentLength), (204, 0));
    });
  });
}
