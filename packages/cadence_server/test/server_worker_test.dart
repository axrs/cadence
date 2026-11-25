import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_server/cadence_server.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

/// The shop with the local root, the local staff and no log output.
Future<App<ShopRoot, ShopDeps>> shopApp() async => buildShopApp(
  (await localRoot()).valueOrNull!,
  auth: StaffAuthenticator.local(),
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
).valueOrNull!;

Checked<String> _readNothing(RequestReader r) => r.build(() => '');

/// Answers `204` for each note.
final class _SaveNote extends ActionHandler<String> {
  const _SaveNote();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => const Reply.noContent();
}

/// An app with `POST /notes`, with a body of 64 bytes or less.
App<Object?, Object?> notesApp() => App.build<Object?, Object?>(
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

/// The status, the `Content-Type` and the decoded JSON body of a `GET` to [url].
Future<(int, String?, Object?)> getJson(Uri url) async {
  final client = HttpClient();
  try {
    final response = await (await client.getUrl(url)).close();
    final body = await response.transform(utf8.decoder).join();
    return (response.statusCode, response.headers.contentType?.mimeType, jsonDecode(body));
  } finally {
    client.close();
  }
}

void main() {
  test('one worker serves GetProduct of the shop over HTTP, and a bad id is a problem', () async {
    final worker = (await ServerWorker.start(await shopApp(), port: 0)).valueOrNull!;
    addTearDown(worker.close);
    expect(worker.port, isNot(0));
    expect(worker.port, worker.uri.port);

    final (status, type, product) = await getJson(worker.uri.resolve('/products/prd_1'));
    expect((status, type), (200, 'application/json'));
    expect(product, allOf(containsPair('id', 'prd_1'), containsPair('name', 'Desk lamp')));

    final (badStatus, badType, problem) = await getJson(worker.uri.resolve('/products/lamp'));
    expect((badStatus, badType), (422, 'application/problem+json'));
    expect(((problem! as Map)['issues'] as List).single, containsPair('pointer', '/path/productId'));
  });

  test('a chunked body over the limit gets a 413, and the client sees it', () async {
    final worker = (await ServerWorker.start(notesApp(), port: 0)).valueOrNull!;
    addTearDown(worker.close);
    final client = HttpClient();
    addTearDown(client.close);
    final request = await client.postUrl(worker.uri.resolve('/notes'));
    request.headers
      ..chunkedTransferEncoding = true
      ..contentType = .json;
    request.write(jsonEncode('x' * 4096));
    final response = await request.close();
    await response.drain<void>();
    expect(response.statusCode, 413);
  });

  test('binds localhost on 127.0.0.1, and the URL has the bound address', () async {
    final worker = (await ServerWorker.start(notesApp(), port: 0)).valueOrNull!;
    addTearDown(worker.close);
    expect(worker.server.address, InternetAddress.loopbackIPv4);
    expect(worker.uri.toString(), 'http://127.0.0.1:${worker.port}');
  });

  test('a host name that does not resolve gives a Fail with Unavailable, and does not throw', () async {
    final worker = await ServerWorker.start(notesApp(), host: 'no-such-host.invalid', port: 0);
    expect(worker.issuesOrNull?.single.kind, isA<Unavailable>());
  });

  test('if the port is in use, start gives a Fail with Unavailable', () async {
    final first = (await ServerWorker.start(notesApp(), port: 0)).valueOrNull!;
    addTearDown(first.close);
    final second = await ServerWorker.start(notesApp(), port: first.port);
    expect(second.issuesOrNull?.single.kind, isA<Unavailable>());
  });
}
