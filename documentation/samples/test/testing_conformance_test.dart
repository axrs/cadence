import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/concepts/architecture.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:cadence_lambda_test/cadence_lambda_test.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

// #docregion adapter
/// The shelf adapter under the suite: a real port on the loopback address, and a real HTTP client.
final class ShelfUnderTest implements AdapterUnderTest {
  HttpServer? _server;
  final _client = HttpClient()..autoUncompress = false;
  final _queue = AfterResponseQueue();

  /// The headers that `dart:io` adds. The suite ignores them.
  @override
  Set<String> get transportHeaders => {
    'date',
    'content-length',
    'transfer-encoding',
    'x-frame-options',
    'x-content-type-options',
    'x-xss-protection',
  };

  @override
  Future<void> start(App<Object?, Object?> app) async {
    final server = _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final handler = toShelf(app, afterResponse: _queue);
    server.listen((request) => handleHttpRequest(handler, request));
  }

  @override
  Future<RawResponse> send(RawRequest request) async {
    final server = _server!;
    final outgoing = await _client.openUrl(
      request.method.value,
      Uri.parse('http://${server.address.host}:${server.port}${request.uri}'),
    );
    for (final MapEntry(:key, :value) in request.headers.entries) {
      outgoing.headers
        ..noFolding(key)
        ..add(key, value, preserveHeaderCase: true);
    }
    await outgoing.addStream(request.body.read());
    final incoming = await outgoing.close();
    var headers = const Headers.empty();
    String? contentType;
    String? contentEncoding;
    incoming.headers.forEach((name, values) {
      for (final value in values) {
        switch (name) {
          case 'content-type':
            contentType = value;
          case 'content-encoding':
            contentEncoding = value;
          default:
            headers = headers.add(name, value);
        }
      }
    });
    final bytes = [for (final chunk in await incoming.toList()) ...chunk];
    return RawResponse(
      status: incoming.statusCode,
      headers: headers,
      body: EncodedBody.bytes(bytes, contentType: contentType, contentEncoding: contentEncoding),
    );
  }

  @override
  Future<void> stop() async {
    _client.close(force: true);
    await _server?.close(force: true);
    await _queue.drain();
  }
}
// #enddocregion adapter

void main() {
  // #docregion suites
  runAdapterConformance('InMemoryAdapter', InMemoryAdapter.new); // The reference, with no transport.
  runAdapterConformance('ShelfUnderTest', ShelfUnderTest.new);
  runAdapterConformance('LambdaV2Adapter', LambdaV2Adapter.new); // API Gateway HTTP APIs.

  runIdempotencyStoreConformance('FakeIdempotencyStore', () async => FakeIdempotencyStoreUnderTest());
  runOutboxStoreConformance('FakeOutboxStore', () async => FakeOutboxStoreUnderTest());
  runJobStoreConformance('FakeJobStore', () async => FakeJobStoreUnderTest());
  runRateLimitStoreConformance('InMemoryRateLimitStore', () async => InMemoryRateLimitStoreUnderTest());
  runSessionStoreConformance('InMemorySessionStore', () async => InMemorySessionStoreUnderTest());
  // #enddocregion suites

  // #docregion lambda
  test('an event of API Gateway goes through the Lambda loop to the app', () async {
    final event = await MkEvents.apiGatewayV2(MkRequest.get('/notes/nte_1'));
    final api = MkRuntimeApi()..enqueue(event);
    await LambdaRuntime(api).serve(
      init: () => buildNotesApp((notes: NoteStore({'nte_1': const Note('Buy milk')}))),
    );
    final response = api.takeResponse();
    expect(response, isPass(containsPair('statusCode', 200)));
    expect(api.log, contains('POST /invocation/request-1/response'));
  });
  // #enddocregion lambda
}
