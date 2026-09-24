import 'dart:convert';
import 'dart:io';

import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:test/test.dart';

/// Serves [handler] on a local port, sends `GET /` and gives the response with its body as text.
Future<(HttpClientResponse, String)> fetch(shelf.Handler handler) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) => handleHttpRequest(request, handler));
  final client = HttpClient();
  try {
    final request = await client.getUrl(Uri.parse('http://${server.address.host}:${server.port}/'));
    final response = await request.close();
    return (response, await utf8.decodeStream(response));
  } finally {
    client.close(force: true);
    await server.close(force: true);
  }
}

void main() {
  test('writes each value of a repeated header on its own line', () async {
    final (response, _) = await fetch(
      (_) => shelf.Response.ok(
        '',
        headers: {
          'x-repeat': ['one', 'two'],
        },
      ),
    );
    expect(response.headers['x-repeat'], ['one', 'two']);
  });

  test('adds no Content-Type and no X-Powered-By, and adds a Date', () async {
    final (response, body) = await fetch((_) => shelf.Response(204));
    expect((response.statusCode, body), (204, ''));
    expect(response.headers.value('content-type'), isNull);
    expect(response.headers.value('x-powered-by'), isNull);
    expect(response.headers.date, isNotNull);
  });

  test('keeps the Content-Type of the response', () async {
    final (response, body) = await fetch(
      (_) => shelf.Response.ok('{}', headers: {'content-type': 'application/json'}),
    );
    expect((response.headers.value('content-type'), body), ('application/json', '{}'));
  });

  test('sends a body of unknown length in chunks', () async {
    final (response, body) = await fetch(
      (_) => shelf.Response.ok(Stream.fromIterable([utf8.encode('hel'), utf8.encode('lo')])),
    );
    expect((response.headers.chunkedTransferEncoding, body), (true, 'hello'));
  });

  test('gives a 500 with no body if the handler throws', () async {
    final (response, _) = await fetch((_) => throw StateError('broken'));
    expect(response.statusCode, 500);
  });

  test('gives the handler the method, the uri, each header value and the body', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    late shelf.Request got;
    late String body;
    server.listen(
      (request) => handleHttpRequest(request, (shelf.Request request) async {
        got = request;
        body = await request.readAsString();
        return shelf.Response(204);
      }),
    );
    final client = HttpClient();
    final request = await client.postUrl(Uri.parse('http://${server.address.host}:${server.port}/a?b=1'));
    request.headers
      ..noFolding('x-repeat')
      ..add('x-repeat', 'one')
      ..add('x-repeat', 'two');
    request.write('hello');
    await (await request.close()).drain<void>();
    client.close(force: true);
    await server.close(force: true);
    expect((got.method, got.requestedUri.path, got.requestedUri.query, body), ('POST', '/a', 'b=1', 'hello'));
    expect(got.headersAll['x-repeat'], ['one', 'two']);
  });

  test('gives the connection to the shelf request, so ClientIp.socket finds the peer', () async {
    final (_, body) = await fetch((request) => shelf.Response.ok('${const ClientIp.socket().resolve(request)}'));
    expect(body, '127.0.0.1');
  });
}
