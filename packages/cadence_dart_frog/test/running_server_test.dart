import 'dart:io';

import 'package:cadence/cadence.dart' as cadence;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_dart_frog/cadence_dart_frog.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:dart_frog/dart_frog.dart';

/// Serves the app with `cadenceApp` and `cadenceProvider` on a free port of the loopback address.
///
/// dart_frog makes the server, so cadence does not control the idle time or the write time. The suite runs only the
/// group of the body timeout.
final class DartFrogServerUnderTest implements ServerUnderTest {
  HttpServer? _server;

  @override
  Future<int> start(cadence.App<Object?, Object?> app, {Duration? idle}) async {
    final server = _server = await serve(
      cadenceApp.use(cadenceProvider(() => Pass(app))),
      InternetAddress.loopbackIPv4,
      0,
    );
    return server.port;
  }

  @override
  Future<void> stop() async => _server?.close(force: true);
}

void main() {
  runServerConformance('dart_frog', DartFrogServerUnderTest.new, groups: {.bodyTimeout});
}
