/// Runs the showcase scenarios on `cadence_server`, with the supervisor and two worker processes.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/scenario_runner.dart';

void main() => runShowcaseScenarios('cadence_server', _ServerAdapter.new);

/// Starts `test/server/serve_showcase.dart`, and sends each request through a real HTTP connection to the port of
/// the supervisor.
///
/// Each worker builds its own showcase app, so the adapter does not use the app of [start]. The state of the apps
/// is in memory, and each worker has its own state. Thus the client keeps one connection, and the supervisor gives
/// the whole run to one worker. A response that closes the connection moves the next requests to the other worker.
final class _ServerAdapter implements AdapterUnderTest {
  final HttpClient _client = HttpClient()
    ..autoUncompress = false
    ..maxConnectionsPerHost = 1;
  final _errors = StringBuffer();
  Process? _process;
  Uri? _url;

  /// The headers that `dart:io` adds to each response.
  @override
  Set<String> get transportHeaders => {'date', 'content-length', 'transfer-encoding'};

  @override
  Future<void> start(App<Object?, Object?> app) async {
    final process = _process = await Process.start(Platform.resolvedExecutable, ['test/server/serve_showcase.dart']);
    process.stderr.transform(utf8.decoder).listen(_errors.write);
    // Read all output of the supervisor. If the pipe closes, the supervisor cannot write and stops.
    final lines = process.stdout.transform(utf8.decoder).transform(const LineSplitter()).asBroadcastStream();
    lines.listen((_) {});
    final listening = await lines
        .firstWhere((line) => line.startsWith('Listening on '))
        .timeout(const Duration(seconds: 90), onTimeout: () => fail('The server did not start.\n$_errors'));
    _url = Uri.parse(listening.substring('Listening on '.length));
  }

  @override
  Future<RawResponse> send(RawRequest request) async {
    final outgoing = await _client.openUrl(request.method.value, _url!.resolve('${request.uri}'));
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
    // The supervisor and its workers stop on SIGTERM. Windows has no SIGTERM, so there the process stops at once.
    _process?.kill();
    await _process?.exitCode.timeout(const Duration(seconds: 30), onTimeout: () => -1);
  }
}
