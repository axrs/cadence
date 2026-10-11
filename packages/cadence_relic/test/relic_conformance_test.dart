import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_relic/cadence_relic.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:relic/relic.dart' as relic;

/// Serves the app with `cadenceHandler` in a `RelicApp` on a local port, and sends each request through a real HTTP
/// connection.
final class RelicAdapter implements AdapterUnderTest {
  relic.RelicServer? _server;
  final HttpClient _client = HttpClient()..autoUncompress = false;

  /// The headers that relic adds to each response.
  @override
  Set<String> get transportHeaders => {'date', 'content-length', 'transfer-encoding'};

  @override
  Future<void> start(App<Object?, Object?> app) async {
    _server = await (relic.RelicApp()..fallback = cadenceHandler(app)).serve(port: 0);
  }

  @override
  Future<RawResponse> send(RawRequest request) async {
    final uri = Uri.parse('http://localhost:${_server!.port}${request.uri}');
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
          // relic writes the values of a repeated header on one line, except `Set-Cookie`. For a list header,
          // HTTP makes the two forms equal (RFC 9110, section 5.3). Thus split the line again.
          case _ when _listHeaders.contains(name):
            for (final part in value.split(',')) {
              headers = headers.add(name, part.trim());
            }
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
    await _server?.close();
  }
}

/// The response headers that the conformance app sends more than one time. `x-echo-x-repeat` gives back each value
/// of the repeated request header `x-repeat`.
const _listHeaders = {'vary', 'x-echo-x-repeat'};

void main() {
  runAdapterConformance('RelicAdapter', RelicAdapter.new);
}
