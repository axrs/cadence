import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:test/test.dart';

import 'support/round_trip.dart';

void main() {
  group('writeRawResponse', () {
    group('of JSON with a repeated header', () {
      late HttpClientResponse response;
      late String body;
      setUp(() async {
        final (server, _) = await serve(
          (_) => RawResponse(
            status: 200,
            headers: const Headers.empty().add('set-cookie', 'a=1; Path=/').add('set-cookie', 'b=2; Path=/'),
            body: EncodedBody.bytes(utf8.encode('{"id":"nte_1"}'), contentType: 'application/json'),
          ),
        );
        addTearDown(server.close);
        (response, body) = await send(server, 'GET', '/');
      });

      test('writes each value of a repeated header on its own line', () {
        expect(response.statusCode, 200);
        expect(response.headers['set-cookie'], ['a=1; Path=/', 'b=2; Path=/']);
      });

      test('writes the type, the length and the bytes of the body', () {
        expect(response.headers.contentType?.mimeType, 'application/json');
        expect(response.headers.contentLength, 14);
        expect(body, '{"id":"nte_1"}');
      });

      test('writes a Date', () {
        expect(response.headers.value(HttpHeaders.dateHeader), isNotNull);
      });
    });

    for (final headers in [
      Headers.of({'content-disposition': 'attachment; filename="résumé.pdf"'}),
      Headers.of({'x-note': 'a\u0001b'}),
      Headers.of({'x bad': 'a'}),
    ]) {
      test('the header $headers, which dart:io refuses, gives an empty 500', () async {
        final (server, _) = await serve(
          (_) => RawResponse(
            status: 200,
            headers: headers,
            body: const EncodedBody.bytes([37, 80, 68, 70], contentType: 'application/pdf'),
          ),
        );
        addTearDown(server.close);
        final (response, body) = await send(server, 'GET', '/');
        expect(response.statusCode, 500);
        expect(body, isEmpty);
      });
    }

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
