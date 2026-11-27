import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:test/test.dart';

import 'support/round_trip.dart';

void main() {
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
