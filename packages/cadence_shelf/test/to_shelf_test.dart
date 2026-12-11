import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';

/// Answers each request with its request id and source.
final class Echo implements Interceptor<Object?> {
  const Echo();

  @override
  Future<RawResponse> intercept(Exchange<Object?> exchange, Next<Object?> next) async => RawResponse(
    status: 200,
    headers: const Headers.empty().add('x-source', exchange.request.meta.source),
    body: EncodedBody.bytes(utf8.encode(exchange.request.method.value), contentType: 'text/plain'),
  );
}

Checked<Object?> readNothing(RequestReader r) => r.build(() => null);

App<Object?, Object?> echoApp() => App.build<Object?, Object?>(
  routes: [
    Route.of(
      const Endpoint<Object?>(
        name: 'Echo',
        method: HttpMethod.post,
        path: '/echo',
        incoming: RequestContract<Object?>(name: 'IncomingEcho', read: readNothing),
        authentication: .none,
        idempotency: Idempotency.notApplicable(reason: 'the echo app keeps nothing'),
        responses: {},
      ),
      (_) => throw StateError('The echo interceptor answers each request.'),
    ),
  ],
  root: null,
  work: const UnitOfWork.none(reason: 'a test of the shelf adapter'),
  interceptors: const [Echo()],
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
).valueOrNull!;

shelf.Request request(String method, String path) => shelf.Request(method, Uri.parse('http://localhost:8080$path'));

Checked<String> _readNothing(RequestReader r) => r.build(() => '');

/// Answers `204` for each note.
final class _SaveNote extends ActionHandler<String> {
  const _SaveNote();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => const Reply.noContent();
}

/// An app with `POST /notes`, with a body of 64 bytes or less.
App<Object?, Object?> _notesApp() => App.build<Object?, Object?>(
  routes: [
    Route<String, Object?>.of(
      const Endpoint<String>.post(
        '/notes',
        name: 'SaveNote',
        incoming: RequestContract<String>(name: 'IncomingNote', read: _readNothing, body: .required),
        authentication: .none,
        idempotency: Idempotency.notApplicable(reason: 'a test'),
        maxBodyBytes: 64,
        responses: {204: ResponseSpec.empty()},
      ),
      (_) => const _SaveNote(),
    ),
  ],
  root: null,
  work: const UnitOfWork.none(reason: 'a test of the limit of the body'),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
).valueOrNull!;

/// Sends `POST /notes` with a JSON text of [size] bytes in chunks, with no `Content-Length`, and gives the status.
Future<int> _postChunked(HttpClient client, int port, int size) async {
  final request = await client.post('127.0.0.1', port, '/notes');
  request.headers.contentType = .json;
  request.add(utf8.encode('"${'x' * (size - 2)}"'));
  final response = await request.close();
  await response.drain<void>();
  return response.statusCode;
}

void main() {
  test('a response gets HSTS behind a trusted proxy that ends TLS, and not with ClientIp.socket', () async {
    shelf.Request proxied() =>
        shelf.Request('POST', Uri.parse('http://shop.example/echo'), headers: {'x-forwarded-proto': 'https'});
    final trusted = await toShelf(echoApp(), clientIp: const ClientIp.fromForwarded(trustedHops: 1))(proxied());
    expect(trusted.headers['strict-transport-security'], 'max-age=31536000; includeSubDomains');
    final socket = await toShelf(echoApp())(proxied());
    expect(socket.headers['strict-transport-security'], isNull);
  });

  group('toShelfResponse', () {
    group('of a JSON body with repeated headers', () {
      late shelf.Response response;
      setUp(() {
        response = toShelfResponse(
          RawResponse(
            status: 201,
            headers: const Headers.empty()
                .add('Set-Cookie', 'a=1; Path=/')
                .add('set-cookie', 'b=2; Path=/')
                .add('ETag', '"1"'),
            body: EncodedBody.bytes(utf8.encode('{}'), contentType: 'application/json', contentEncoding: 'identity'),
          ),
        );
      });

      test('keeps the status and each header value', () {
        expect(response.statusCode, 201);
        expect(response.headersAll['set-cookie'], ['a=1; Path=/', 'b=2; Path=/']);
        expect(response.headers['etag'], '"1"');
      });

      test('gives the headers of the body', () {
        expect(
          (response.headers['content-type'], response.headers['content-encoding']),
          ('application/json', 'identity'),
        );
      });

      test('keeps the bytes and their length', () async {
        expect((response.contentLength, await response.readAsString()), (2, '{}'));
      });
    });

    test('lets the body decide the Content-Type of the headers', () {
      Map<String, String> headersOf(EncodedBody body) => toShelfResponse(
        RawResponse(status: 200, headers: const Headers.empty().add('Content-Type', 'text/plain'), body: body),
      ).headers;
      expect(headersOf(.empty)['content-type'], 'text/plain');
      expect(
        headersOf(const EncodedBody.bytes([], contentType: 'text/plain; charset=utf-8'))['content-type'],
        'text/plain',
      );
      expect(
        headersOf(const EncodedBody.bytes([], contentType: 'application/cbor', fixesMediaType: true))['content-type'],
        'application/cbor',
      );
    });

    test('gives a stream body with its length, and does not read it', () async {
      var listened = false;
      final stream = Stream.value(utf8.encode('hello')).map((chunk) {
        listened = true;
        return chunk;
      });
      final response = toShelfResponse(RawResponse(status: 200, body: EncodedBody.stream(stream, length: 5)));
      expect((listened, response.contentLength), (false, 5));
      expect(await response.readAsString(), 'hello');
    });

    test('gives a stream body with no length, and no Content-Length', () {
      final response = toShelfResponse(RawResponse(status: 200, body: EncodedBody.stream(Stream.value([1]))));
      expect(response.headers['content-length'], isNull);
    });

    test('gives an empty body with no Content-Type', () async {
      final response = toShelfResponse(const RawResponse(status: 204));
      expect((response.headers['content-type'], await response.readAsString()), (null, ''));
    });
  });

  group('toShelf', () {
    final handler = toShelf(echoApp());

    test('sends the request to the app, and gives back its response', () async {
      final response = await handler(request('POST', '/echo'));
      expect(
        (response.statusCode, response.headers['x-source'], await response.readAsString()),
        (200, 'shelf', 'POST'),
      );
      expect(response.headers['x-request-id'], matches(RegExp(r'^req_[0-9a-f]{24}$')));
    });

    test('gives the problem of the app for a path with no route', () async {
      final response = await handler(request('GET', '/missing'));
      expect((response.statusCode, response.mimeType), (404, 'application/problem+json'));
    });
  });

  test('with shelf_io, the client sees the 413 of a chunked body over the limit', () async {
    final server = await shelf_io.serve(toShelf(_notesApp()), InternetAddress.loopbackIPv4, 0);
    final client = HttpClient();
    addTearDown(() async {
      client.close(force: true);
      await server.close(force: true);
    });
    final statuses = <int>[];
    await Future.forEach([1, 2, 3], (_) async => statuses.add(await _postChunked(client, server.port, 200000)));
    expect(statuses, [413, 413, 413]);
    expect(await _postChunked(client, server.port, 10), 204);
  });
}
