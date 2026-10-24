import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_server/cadence_server.dart';
import 'package:cadence_test/cadence_test.dart';

/// Serves the app with one `ServerWorker` on a local port, and sends each request through a real HTTP connection.
final class ServerAdapter implements AdapterUnderTest {
  ServerWorker? _worker;
  final HttpClient _client = HttpClient()..autoUncompress = false;

  /// The headers that `dart:io` adds to each response.
  @override
  Set<String> get transportHeaders => {'date', 'content-length', 'transfer-encoding'};

  @override
  Future<void> start(App<Object?, Object?> app) async {
    _worker = (await ServerWorker.start(app, host: InternetAddress.loopbackIPv4, port: 0)).valueOrNull;
  }

  @override
  Future<RawResponse> send(RawRequest request) async {
    final outgoing = await _client.openUrl(request.method.value, _worker!.url.resolve('${request.uri}'));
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
    await _worker?.stop();
  }
}

void main() {
  runAdapterConformance('ServerAdapter', ServerAdapter.new);
}
