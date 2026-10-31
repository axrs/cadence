import 'dart:convert';
import 'dart:io';

import 'package:cadence_doc_samples/migration/dart_frog_after.dart';
import 'package:cadence_doc_samples/runtimes/dart_frog.dart';
import 'package:dart_frog/dart_frog.dart';
import 'package:test/test.dart';

void main() {
  late HttpServer server;
  late HttpClient client;

  /// The route files of the test. `host.run` starts the host one time, so each test changes the route.
  late Handler route;

  setUpAll(() async {
    server = await notesHost.run(
      hostMiddleware((context) => route(context)),
      .loopbackIPv4,
      0,
      stopOnSignals: false,
    );
    client = HttpClient();
  });

  tearDownAll(() async {
    client.close(force: true);
    await server.close(force: true);
    await notesHost.stop();
  });

  Future<(int, String)> send(String method, String path) async {
    final response = await (await client.open(method, '127.0.0.1', server.port, path)).close();
    return (response.statusCode, await utf8.decodeStream(response));
  }

  test('mode A: the file of the route gives each method to its cadence routes', () async {
    route = (context) => afterNote(context, context.request.uri.pathSegments.last);
    expect(await send('GET', '/notes/nte_1'), (200, '{"text":"Buy milk"}'));
    expect((await send('DELETE', '/notes/nte_1')).$1, 405);
  });

  test('mode B: the catch-all gives each request to the app', () async {
    route = (context) => afterOther(context, context.request.uri.path);
    expect(await send('GET', '/notes/nte_1'), (200, '{"text":"Buy milk"}'));
    expect((await send('GET', '/nothing')).$1, 404);
  });
}
