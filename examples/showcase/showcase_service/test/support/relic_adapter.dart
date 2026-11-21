import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_relic/cadence_relic.dart';
import 'package:cadence_test/cadence_test.dart';

/// Serves the app with `startRelic` on a local port, and sends each request through a real HTTP connection.
///
/// The `dart:io` client does not add `accept-encoding` and does not follow a redirect, so the response is the
/// response of the app.
final class RelicAdapter implements AdapterUnderTest {
  CadenceRelicServer? _server;
  final HttpClient _client = HttpClient()..autoUncompress = false;

  /// The headers that relic adds to each response.
  @override
  Set<String> get transportHeaders => {'date', 'content-length', 'transfer-encoding'};

  @override
  Future<void> start(App<Object?, Object?> app) async {
    final started = await startRelic(() async => Pass(app), port: 0, out: StringBuffer());
    _server = started.valueOrNull;
    if (_server == null) throw StateError('relic did not start: $started');
  }

  @override
  Future<RawResponse> send(RawRequest request) async {
    final outgoing = await _client.openUrl(request.method.value, _server!.url.resolve('${request.uri}'));
    outgoing
      ..followRedirects = false
      ..headers.removeAll('accept-encoding');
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
    await _server?.stop();
    await _server?.close();
  }
}

/// The list headers that the showcase can send more than one time.
const _listHeaders = {'vary'};
