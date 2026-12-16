import 'dart:io';

import 'package:cadence/cadence.dart' hide RequestContext;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_dart_frog/cadence_dart_frog.dart';
import 'package:cadence_dart_frog/src/frog_server.dart';
import 'package:cadence_io/cadence_io.dart' show ServerTimeouts;
import 'package:cadence_test/cadence_test.dart';
import 'package:dart_frog/dart_frog.dart' show HandlerUse;

/// Serves the app in mode B of dart_frog, `cadenceProvider` with `cadenceApp`, on a local port. Sends each request
/// through a real HTTP connection.
final class DartFrogAdapter implements AdapterUnderTest {
  HttpServer? _server;
  final HttpClient _client = HttpClient()..autoUncompress = false;
  final queue = AfterResponseQueue();

  /// The headers that `dart:io` and dart_frog add to each response. `serveFrog` clears the default headers of
  /// `dart:io`.
  @override
  Set<String> get transportHeaders => {'date', 'content-length', 'transfer-encoding', 'x-powered-by'};

  @override
  Future<void> start(App<Object?, Object?> app) async {
    _server = (await serveFrog(
      cadenceApp.use(cadenceProvider(() => Pass(app), afterResponse: queue)),
      InternetAddress.loopbackIPv4,
      0,
      timeouts: ServerTimeouts.standard,
    )).valueOrNull;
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
          // The `serve` of dart_frog (`shelf_io`) writes the values of a repeated header on one line, except
          // `Set-Cookie`. For a list header, HTTP makes the two forms equal (RFC 9110, section 5.3). Thus split the
          // line again.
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
    // The `serve` of dart_frog (`shelf_io`) keeps the default `Content-Type` of `dart:io` on a response with no body.
    // A handler cannot remove it. Thus a response with no body and this type has no type of its own.
    if (bytes.isEmpty && contentType == _ioDefaultType) contentType = null;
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

/// The response headers that the conformance app sends more than one time. `x-echo-x-repeat` gives back each value
/// of the repeated request header `x-repeat`.
const _listHeaders = {'vary', 'x-echo-x-repeat'};

/// The `Content-Type` that `dart:io` gives to each response that does not set one.
const _ioDefaultType = 'text/plain; charset=utf-8';

void main() {
  runAdapterConformance('DartFrogAdapter', DartFrogAdapter.new);
}
