import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:cadence_test/cadence_test.dart';

/// Serves the app with `toShelf` and `handleHttpRequest` on a local port, and sends each request through a real
/// HTTP connection.
final class ShelfAdapter implements AdapterUnderTest {
  HttpServer? _server;
  final HttpClient _client = HttpClient()..autoUncompress = false;
  final queue = AfterResponseQueue();

  /// The headers that `dart:io` adds to each response. The server clears the default headers, as `serveShelf` does.
  @override
  Set<String> get transportHeaders => {'date', 'content-length', 'transfer-encoding'};

  @override
  Future<void> start(App<Object?, Object?> app) async {
    final server = _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0)
      ..defaultResponseHeaders.clear();
    final handler = toShelf(app, afterResponse: queue);
    server.listen((request) => handleHttpRequest(handler, request));
  }

  @override
  Future<RawResponse> send(RawRequest request) async {
    final server = _server!;
    final uri = Uri.parse('http://${server.address.host}:${server.port}${request.uri}');
    final outgoing = await _client.openUrl(request.method.value, uri);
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
    await queue.drain();
  }
}

void main() {
  runAdapterConformance('ShelfAdapter', ShelfAdapter.new);
}
