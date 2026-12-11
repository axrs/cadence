import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:test/test.dart';

/// Serves [handler] on a local port, sends `GET` [target] and gives the response with its body as text.
Future<(HttpClientResponse, String)> fetch(
  shelf.Handler handler, {
  String target = '/',
  void Function(Object error, StackTrace stackTrace)? onError,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) => handleHttpRequest(handler, request, onError: onError));
  final client = HttpClient();
  try {
    final request = await client.getUrl(Uri.parse('http://${server.address.host}:${server.port}$target'));
    final response = await request.close();
    return (response, await utf8.decodeStream(response));
  } finally {
    client.close(force: true);
    await server.close(force: true);
  }
}

/// Sends `POST` with the body `hello` and two values of `x-repeat` to [uri].
Future<void> _postWithRepeatedHeader(Uri uri) async {
  final client = HttpClient();
  final request = await client.postUrl(uri);
  request.headers
    ..noFolding('x-repeat')
    ..add('x-repeat', 'one')
    ..add('x-repeat', 'two');
  request.write('hello');
  await (await request.close()).drain<void>();
  client.close(force: true);
}

/// Calls [send] [count] times, one call after the other, and gives the results.
Future<List<T>> _inTurn<T>(int count, Future<T> Function() send) async {
  final results = <T>[];
  await Future.forEach(List.filled(count, send), (send) async => results.add(await send()));
  return results;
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

  test('sends each chunk when the stream gives it, if the context has no output buffer', () async {
    final chunks = StreamController<List<int>>();
    addTearDown(chunks.close);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen(
      (request) => handleHttpRequest(
        (_) => shelf.Response.ok(chunks.stream, context: {'shelf.io.buffer_output': false}),
        request,
      ),
    );
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final request = await client.getUrl(Uri.parse('http://127.0.0.1:${server.port}/'));
    chunks.add(utf8.encode('first'));
    final response = await request.close().timeout(const Duration(seconds: 10));
    final first = await response.first.timeout(const Duration(seconds: 10));
    expect(utf8.decode(first), 'first');
  });

  test('gives a 500 with no body, and keeps the server up, if a header has CR or LF', () async {
    final (response, body) = await fetch(
      (_) => shelf.Response.ok('secret', headers: {'content-disposition': 'attachment; filename="a\r\nb.txt"'}),
    );
    expect((response.statusCode, body), (500, ''));
    expect(response.headers.value('content-disposition'), isNull);
  });

  test('gives a 500 if the handler throws', () async {
    final (response, _) = await fetch((_) => throw StateError('broken'));
    expect(response.statusCode, 500);
  });

  test('gives the error and its stack trace to onError, and a 500, if the handler throws', () async {
    final errors = <(Object, StackTrace)>[];
    final (response, _) = await fetch(
      (_) => throw StateError('middleware failed'),
      onError: (error, stackTrace) => errors.add((error, stackTrace)),
    );
    expect(response.statusCode, 500);
    final [(error, stackTrace)] = errors;
    expect('$error', contains('middleware failed'));
    expect('$stackTrace', contains('handle_http_request_test.dart'));
  });

  test('gives a 500, if onError throws', () async {
    final (response, _) = await fetch(
      (_) => throw StateError('middleware failed'),
      onError: (_, _) => throw StateError('the report failed'),
    );
    expect(response.statusCode, 500);
  });

  test('gives a 400 and does not call the handler, if shelf does not accept the target', () async {
    var called = false;
    final errors = <Object>[];
    final (response, _) = await fetch(
      (_) {
        called = true;
        return shelf.Response.ok('');
      },
      target: '/?limit=%FF',
      onError: (error, _) => errors.add(error),
    );
    expect((response.statusCode, called, errors.length), (400, false, 0));
  });

  group('a POST over dart:io', () {
    late shelf.Request got;
    late String body;
    setUp(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen(
        (request) => handleHttpRequest((shelf.Request request) async {
          got = request;
          body = await request.readAsString();
          return shelf.Response(204);
        }, request),
      );
      await _postWithRepeatedHeader(Uri.parse('http://${server.address.host}:${server.port}/a?b=1'));
      await server.close(force: true);
    });

    test('gives the handler the method, the uri and the body', () {
      expect((got.method, got.requestedUri.path, got.requestedUri.query, body), ('POST', '/a', 'b=1', 'hello'));
    });

    test('gives the handler each header value', () {
      expect(got.headersAll['x-repeat'], ['one', 'two']);
    });
  });

  test('gives the connection to the shelf request, so ClientIp.socket finds the peer', () async {
    final (_, body) = await fetch(
      (request) => shelf.Response.ok('${const ClientIp.socket().addressOf(connectionViewOf(request))}'),
    );
    expect(body, '127.0.0.1');
  });

  group('a body that the handler does not read to the end', () {
    late HttpServer server;
    late HttpClient client;

    Future<void> serve(shelf.Handler handler, {int unreadLimit = 1 << 20}) async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) => handleHttpRequest(handler, request, unreadLimit: unreadLimit));
      client = HttpClient();
    }

    tearDown(() async {
      client.close(force: true);
      await server.close(force: true);
    });

    /// Sends `POST /` with [size] bytes. If [chunked] is `true`, the request has no `Content-Length`.
    Future<int> post(int size, {bool chunked = false}) async {
      final request = await client.postUrl(Uri.parse('http://${server.address.host}:${server.port}/'));
      if (!chunked) request.contentLength = size;
      request.add(List.filled(size, 120));
      final response = await request.close();
      await response.drain<void>();
      return response.statusCode;
    }

    for (final size in [80, 4000, 200000]) {
      test('gives the response, if the handler does not read a body of $size bytes', () async {
        await serve((_) => shelf.Response(413));
        expect(await post(size), 413);
      });

      test('gives the response, if the handler does not read a body of $size bytes in chunks', () async {
        await serve((_) => shelf.Response(413));
        expect(await post(size, chunked: true), 413);
      });
    }

    test('gives the response, if the handler cancels its subscription after the first chunk', () async {
      await serve((request) async {
        final first = Completer<void>();
        // The closure reads the variable, so it must be `late`.
        // ignore: avoid-unnecessary-local-late
        late final StreamSubscription<List<int>> subscription;
        subscription = request.read().listen((_) {
          if (!first.isCompleted) first.complete();
        });
        await first.future;
        await subscription.cancel();
        return shelf.Response(413);
      });
      final statuses = await _inTurn(3, () => post(200000, chunked: true));
      expect(statuses, [413, 413, 413]);
    });

    test('closes the connection, if the rest of the body is larger than unreadLimit', () async {
      await serve((_) => shelf.Response(413), unreadLimit: 1000);
      Future<Object> attempt() => post(200000).then<Object>((status) => status, onError: (Object error) => error);
      // The client possibly does not see the response. But each request ends, and the server stays open.
      final attempts = await _inTurn(2, () => attempt().timeout(const Duration(seconds: 5)));
      expect(attempts, everyElement(anyOf(413, isA<Exception>())));
      expect(await post(10), 413);
    });
  });
}
