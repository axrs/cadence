/// Tests the shop on dart_frog in mode B: a real HTTP server that gives each request to the app.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart' hide RequestContext;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_dart_frog/cadence_dart_frog.dart';
import 'package:dart_frog/dart_frog.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

/// The shop on dart_frog in mode B: the catch-all route `routes/[...path].dart` gives each request to `cadenceApp`.
void main() {
  late HttpServer server;
  late HttpClient client;

  setUp(() async {
    final handler = cadenceApp.use(
      cadenceProvider<ShopRoot, ShopDeps>(
        () => localRoot().andThen(
          (ShopRoot root) => buildShopApp(
            root,
            auth: StaffAuthenticator.local(),
            observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
          ),
        ),
      ),
    );
    server = await serve(handler, InternetAddress.loopbackIPv4, 0);
    client = HttpClient();
  });

  tearDown(() async {
    client.close(force: true);
    await server.close(force: true);
  });

  /// Sends a request to the server. Gives the status, the `Content-Type` and the decoded JSON body.
  Future<(int, String?, Object?)> send(String method, String path, {String? token, Object? body}) async {
    final request = await client.open(method, '127.0.0.1', server.port, path);
    if (token != null) request.headers.set('authorization', 'Bearer $token');
    if (body != null) {
      request.headers.contentType = .json;
      request.write(jsonEncode(body));
    }
    final response = await request.close();
    final text = await utf8.decodeStream(response);
    return (response.statusCode, response.headers.contentType?.mimeType, text.isEmpty ? null : jsonDecode(text));
  }

  test('serves GetProduct, and a bad id is a problem', () async {
    final (status, type, product) = await send('GET', '/products/prd_1');
    expect((status, type), (200, 'application/json'));
    expect(product, allOf(containsPair('id', 'prd_1'), containsPair('name', 'Desk lamp')));
    final (badStatus, badType, problem) = await send('GET', '/products/lamp');
    expect((badStatus, badType), (422, 'application/problem+json'));
    expect(((problem! as Map)['issues'] as List).single, containsPair('pointer', '/path/productId'));
  });

  test('serves the OpenAPI document', () async {
    final (docStatus, _, document) = await send('GET', '/openapi.json');
    expect(docStatus, 200);
    expect((document! as Map)['paths'], contains('/products/{productId}'));
  });

  test('gives 404 to a path with no route, and 405 to a method that the route does not have', () async {
    final (missing, _, _) = await send('GET', '/nothing');
    final (wrong, _, _) = await send('PATCH', '/openapi.json');
    expect((missing, wrong), (404, 405));
  });

  for (final (path, type) in [('/openapi', 'text/html'), ('/openapi/viewer.css', 'text/css')]) {
    test('serves $path as $type', () async {
      final response = await (await client.open('GET', '127.0.0.1', server.port, path)).close();
      await response.drain<void>();
      expect((response.statusCode, response.headers.contentType?.mimeType), (200, type));
    });
  }

  test('gives 401 to a write with no caller', () async {
    final (anonymous, _, _) = await send('POST', '/products', body: const {'name': 'Desk'});
    expect(anonymous, 401);
  });
}
