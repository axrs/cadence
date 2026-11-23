import 'dart:async';
import 'dart:io';

import 'package:cadence_io/cadence_io.dart';
import 'package:test/test.dart';

/// Sends [head] on a raw connection to a server, and gives the headers of the request that the server got.
Future<Map<String, List<String>>> _headersOfRequest(String head) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  final got = Completer<Map<String, List<String>>>();
  server.listen((request) {
    got.complete(headersOfHttpRequest(request));
    unawaited(request.response.close());
  });
  final client = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
  addTearDown(client.destroy);
  client.write(head);
  await client.flush();
  return got.future.timeout(const Duration(seconds: 10));
}

void main() {
  group('newRequestId', () {
    test('gives req_ and 24 hexadecimal digits', () {
      expect(newRequestId(), matches(RegExp(r'^req_[0-9a-f]{24}$')));
    });

    test('gives a new id for each call', () {
      expect(newRequestId(), isNot(newRequestId()));
    });
  });

  group('headersOfHttpRequest', () {
    test('gives each value with the lowercase name, and no Transfer-Encoding', () async {
      final headers = await _headersOfRequest(
        'POST / HTTP/1.1\r\nHost: localhost\r\nX-Note: a\r\nX-Note: b\r\n'
        'Transfer-Encoding: chunked\r\n\r\n0\r\n\r\n',
      );
      expect(headers['x-note'], ['a', 'b']);
      expect(headers['host'], ['localhost']);
      expect(headers.containsKey('transfer-encoding'), isFalse);
    });
  });
}
