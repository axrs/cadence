import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart' as cadence;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_dart_frog/cadence_dart_frog.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:dart_frog/dart_frog.dart';
import 'package:test/test.dart';

Checked<String> _readId(RequestReader r) {
  final id = r.path('productId', const TextRule());
  return r.build(() => id.value);
}

/// Answers the product as JSON.
final class _GetProduct extends cadence.ActionHandler<String> {
  const _GetProduct();

  @override
  Future<cadence.Reply> handle(String incoming, cadence.RequestContext ctx) async => cadence.Reply.ok(
    cadence.RawPayload(
      cadence.EncodedBody.bytes(utf8.encode(jsonEncode({'id': incoming})), contentType: 'application/json'),
    ),
  );
}

/// Keeps the facts of each request that gets to a route.
final class _Spy implements cadence.Interceptor<Object?> {
  final metas = <cadence.RequestMeta>[];

  @override
  Future<cadence.RawResponse> intercept(cadence.Exchange<Object?> exchange, cadence.Next<Object?> next) {
    metas.add(exchange.request.meta);
    return next(exchange);
  }
}

Checked<cadence.App<Object?, Object?>> _shop(_Spy spy) => cadence.App.build<Object?, Object?>(
  routes: [
    cadence.Route<String, Object?>.of(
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
  work: const cadence.UnitOfWork.none(reason: 'a test of the dart_frog adapter'),
  interceptors: [spy],
  observability: cadence.Observability(logs: cadence.LogPolicy.json(write: (_) {}, summary: false)),
);

Checked<String> _readNothing(RequestReader r) => r.build(() => '');

/// Answers `204` for each note.
final class _SaveNote extends cadence.ActionHandler<String> {
  const _SaveNote();

  @override
  Future<cadence.Reply> handle(String incoming, cadence.RequestContext ctx) async => const cadence.Reply.noContent();
}

/// An app with `POST /notes`, with a body of 64 bytes or less.
cadence.App<Object?, Object?> _notesApp() => cadence.App.build<Object?, Object?>(
  routes: [
    cadence.Route<String, Object?>.of(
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
  work: const cadence.UnitOfWork.none(reason: 'a test of the limit of the body'),
  observability: cadence.Observability(logs: cadence.LogPolicy.json(write: (_) {}, summary: false)),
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
  late HttpServer server;
  late HttpClient client;
  late _Spy spy;

  setUp(() async {
    spy = _Spy();
    final queue = cadence.AfterResponseQueue();
    final handler = cadenceApp.use(
      cadenceProvider(() => _shop(spy), afterResponse: queue, clientIp: const ClientIp.fromForwarded(trustedHops: 1)),
    );
    server = await serve(handler, InternetAddress.loopbackIPv4, 0);
    client = HttpClient();
  });

  tearDown(() async {
    client.close(force: true);
    await server.close(force: true);
  });

  Future<(HttpClientResponse, String)> send(
    String method,
    String path, {
    Map<String, String> headers = const {},
  }) async {
    final request = await client.open(method, '127.0.0.1', server.port, path);
    headers.forEach(request.headers.set);
    final response = await request.close();
    return (response, await utf8.decodeStream(response));
  }

  test('the catch-all route sends each request to the app, with the source dart_frog', () async {
    final (response, body) = await send('GET', '/products/prd_1', headers: {'x-forwarded-for': '203.0.113.9'});
    expect((response.statusCode, response.headers.contentType?.mimeType), (200, 'application/json'));
    expect(jsonDecode(body), {'id': 'prd_1'});
    final meta = spy.metas.single;
    expect((meta.source, meta.clientIp), (dartFrogSource, '203.0.113.9'));
    expect(meta.raw, isA<Request>());
    expect(meta.requestId, startsWith('req_'));
  });

  test('the app gives its own 404, and its own 405 with Allow', () async {
    final (missing, missingBody) = await send('GET', '/missing');
    expect((missing.statusCode, missing.headers.contentType?.mimeType), (404, 'application/problem+json'));
    expect(jsonDecode(missingBody), containsPair('status', 404));
    final (wrong, _) = await send('DELETE', '/products/prd_1');
    expect(wrong.statusCode, 405);
    expect(wrong.headers.value('allow'), contains('GET'));
    expect(spy.metas, isEmpty);
  });

  test('the client sees the 413 of a chunked body over the limit', () async {
    final notes = await serve(
      cadenceApp.use(cadenceProvider(() => Pass(_notesApp()))),
      InternetAddress.loopbackIPv4,
      0,
    );
    addTearDown(() => notes.close(force: true));
    final statuses = <int>[];
    await Future.forEach([1, 2, 3], (_) async => statuses.add(await _postChunked(client, notes.port, 200000)));
    expect(statuses, [413, 413, 413]);
    expect(await _postChunked(client, notes.port, 10), 204);
  });
}
