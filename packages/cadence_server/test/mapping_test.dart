import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:cadence_server/cadence_server.dart';
import 'package:test/test.dart';

/// Opens a `dart:io` server that changes each request with [fromHttpRequest], and answers with [respond].
Future<(HttpServer, List<RawRequest>)> serve(
  RawResponse Function(RawRequest request) respond, {
  ClientIp clientIp = const ClientIp.socket(),
}) async {
  final server = await HttpServer.bind('localhost', 0);
  server.defaultResponseHeaders.clear();
  final seen = <RawRequest>[];
  // The test server answers each request on its own. The stream does not wait for the answer.
  // ignore: avoid-passing-async-when-sync-expected
  server.listen((request) async {
    final raw = fromHttpRequest(request, clientIp: clientIp);
    seen.add(raw);
    await raw.body.read().drain<void>();
    await writeRawResponse(respond(raw), request.response);
  });
  return (server, seen);
}

/// Sends [method] to [path] with [headers], and gives the response with its body as text.
Future<(HttpClientResponse, String)> send(
  HttpServer server,
  String method,
  String path, {
  Map<String, List<String>> headers = const {},
}) async {
  final client = HttpClient();
  try {
    final request = await client.openUrl(method, Uri.parse('http://localhost:${server.port}$path'));
    for (final MapEntry(:key, :value) in headers.entries) {
      request.headers.noFolding(key);
      for (final item in value) {
        request.headers.add(key, item);
      }
    }
    final response = await request.close();
    return (response, await response.transform(utf8.decoder).join());
  } finally {
    client.close();
  }
}

void main() {
  group('fromHttpRequest', () {
    test('keeps each value of a repeated header, and gives the source, the request id and the client', () async {
      final (server, seen) = await serve((_) => const RawResponse(status: 204));
      addTearDown(server.close);
      await send(
        server,
        'GET',
        '/notes?tag=a',
        headers: {
          'cookie': ['a=1', 'b=2'],
          'x-forwarded-for': ['203.0.113.7'],
        },
      );
      final request = seen.single;
      expect(request.method, HttpMethod.get);
      expect(request.uri, Uri.parse('http://localhost:${server.port}/notes?tag=a'));
      expect(request.headers.values('cookie'), ['a=1', 'b=2']);
      expect(request.meta.source, 'server');
      expect(request.meta.requestId, matches(RegExp(r'^req_[0-9a-f]{24}$')));
      expect(request.meta.clientIp, anyOf('127.0.0.1', '::1'), reason: 'the default trusts no header');
      expect(request.meta.raw, isA<HttpRequest>());
    });

    test('a client cannot change the scheme with X-Forwarded-Proto, but a trusted proxy can', () async {
      final (direct, seenDirect) = await serve((_) => const RawResponse(status: 204));
      addTearDown(direct.close);
      final (proxied, seenProxied) = await serve(
        (_) => const RawResponse(status: 204),
        clientIp: const ClientIp.fromForwarded(trustedHops: 1),
      );
      addTearDown(proxied.close);
      const headers = {
        'x-forwarded-proto': ['https'],
        'x-forwarded-for': ['203.0.113.7'],
      };
      await send(direct, 'GET', '/', headers: headers);
      await send(proxied, 'GET', '/', headers: headers);
      expect(seenDirect.single.uri.scheme, 'http');
      expect((seenProxied.single.uri.scheme, seenProxied.single.meta.clientIp), ('https', '203.0.113.7'));
    });
  });

  group('writeRawResponse', () {
    test('writes each value of a repeated header on its own line, and the type and the length of the body', () async {
      final (server, _) = await serve(
        (_) => RawResponse(
          status: 200,
          headers: const Headers.empty().add('set-cookie', 'a=1; Path=/').add('set-cookie', 'b=2; Path=/'),
          body: EncodedBody.bytes(utf8.encode('{"id":"nte_1"}'), contentType: 'application/json'),
        ),
      );
      addTearDown(server.close);
      final (response, body) = await send(server, 'GET', '/');
      expect(response.statusCode, 200);
      expect(response.headers['set-cookie'], ['a=1; Path=/', 'b=2; Path=/']);
      expect(response.headers.contentType?.mimeType, 'application/json');
      expect(response.headers.contentLength, 14);
      expect(response.headers.value(HttpHeaders.dateHeader), isNotNull);
      expect(body, '{"id":"nte_1"}');
    });

    test('a header that dart:io refuses gives an empty 500, not the status with no headers', () async {
      for (final headers in [
        Headers.of({'content-disposition': 'attachment; filename="résumé.pdf"'}),
        Headers.of({'x-note': 'a\u0001b'}),
        Headers.of({'x bad': 'a'}),
      ]) {
        final (server, _) = await serve(
          (_) => RawResponse(
            status: 200,
            headers: headers,
            body: const EncodedBody.bytes([37, 80, 68, 70], contentType: 'application/pdf'),
          ),
        );
        addTearDown(server.close);
        final (response, body) = await send(server, 'GET', '/');
        expect(response.statusCode, 500, reason: '$headers');
        expect(body, isEmpty);
      }
    });

    test('sends no default header of dart:io, and no Content-Type for a body with no type', () async {
      final (server, _) = await serve((_) => const RawResponse(status: 204));
      addTearDown(server.close);
      final (response, body) = await send(server, 'DELETE', '/notes/nte_1');
      expect(response.statusCode, 204);
      expect(response.headers.contentType, isNull);
      expect(response.headers['x-frame-options'], isNull);
      expect(body, isEmpty);
    });

    test('sends a stream with no known length in chunks, and a stream with a length with Content-Length', () async {
      final (server, _) = await serve(
        (request) => RawResponse(
          status: 200,
          body: EncodedBody.stream(
            Stream.fromIterable([utf8.encode('one '), utf8.encode('two')]),
            contentType: 'text/plain',
            length: request.uri.path == '/known' ? 7 : null,
          ),
        ),
      );
      addTearDown(server.close);
      final (chunked, chunkedBody) = await send(server, 'GET', '/unknown');
      expect((chunked.headers.chunkedTransferEncoding, chunkedBody), (true, 'one two'));
      final (known, knownBody) = await send(server, 'GET', '/known');
      expect((known.headers.contentLength, knownBody), (7, 'one two'));
    });

    test('a HEAD request gets the headers and no body', () async {
      final (server, _) = await serve(
        (_) => RawResponse(status: 200, body: EncodedBody.bytes(utf8.encode('hello'), contentType: 'text/plain')),
      );
      addTearDown(server.close);
      final (response, body) = await send(server, 'HEAD', '/');
      expect((response.statusCode, response.headers.contentLength, body), (200, 5, ''));
    });
  });
}
