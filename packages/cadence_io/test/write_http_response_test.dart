import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence_io/cadence_io.dart';
import 'package:test/test.dart';

/// Answers one request with [write], and gives the text of the response that the client got.
Future<String> _wire(Future<void> Function(HttpResponse out) write) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server
    ..defaultResponseHeaders.clear()
    ..listen((request) => unawaited(write(request.response)));
  final client = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
  addTearDown(client.destroy);
  client.write('GET / HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n');
  await client.flush();
  return utf8.decoder.bind(client).join().timeout(const Duration(seconds: 10));
}

void main() {
  group('a response with a repeated header and a wrong length', () {
    late String wire;
    setUp(() async {
      wire = await _wire(
        (out) => writeHttpResponse(
          out,
          status: 200,
          headers: const {
            'set-cookie': ['a=1', 'b=2'],
            'content-length': ['99'],
          },
          body: Stream.value(utf8.encode('hello')),
          length: 5,
        ),
      );
    });

    test('writes the status line and each value of the header on its own line', () {
      expect(wire, startsWith('HTTP/1.1 200 OK\r\n'));
      expect(wire, contains('set-cookie: a=1\r\nset-cookie: b=2\r\n'));
    });

    test('writes a Date', () {
      expect(wire, contains('date: '));
    });

    test('writes the length of the body, and no type', () {
      expect(wire, contains('content-length: 5\r\n'));
      expect(wire, isNot(contains('content-type')));
      expect(wire, endsWith('\r\n\r\nhello'));
    });
  });

  test('sends a body with no length in chunks', () async {
    final wire = await _wire(
      (out) => writeHttpResponse(out, status: 200, headers: const {}, body: Stream.value(utf8.encode('hi'))),
    );
    expect(wire, contains('transfer-encoding: chunked\r\n'));
    expect(wire, contains('\r\n2\r\nhi\r\n0\r\n\r\n'));
  });

  test('keeps the Date of the headers', () async {
    final wire = await _wire(
      (out) => writeHttpResponse(
        out,
        status: 204,
        headers: const {
          'Date': ['Tue, 01 Dec 2026 00:00:00 GMT'],
        },
        body: Stream.value(utf8.encode('dropped')),
      ),
    );
    expect(wire, startsWith('HTTP/1.1 204 No Content\r\n'));
    expect(RegExp('date: ', caseSensitive: false).allMatches(wire), hasLength(1));
    expect(wire, isNot(contains('dropped')));
  });

  test('writes an empty 500 with a Date for a header that dart:io refuses', () async {
    final wire = await _wire(
      (out) => writeHttpResponse(
        out,
        status: 200,
        headers: const {
          'x-note': ['a\r\nx-injected: b'],
        },
        body: Stream.value(utf8.encode('hello')),
        length: 5,
      ),
    );
    expect(wire, startsWith('HTTP/1.1 500 Internal Server Error\r\n'));
    expect(wire, contains('date: '));
    expect(wire, contains('content-length: 0\r\n'));
    expect(wire, isNot(contains('x-injected')));
  });
}
