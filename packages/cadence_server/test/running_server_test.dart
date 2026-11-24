import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_server/cadence_server.dart';
import 'package:cadence_test/cadence_test.dart';

/// Starts the app with `ServerWorker.start` on a free port of the loopback address.
final class ServerWorkerUnderTest implements ServerUnderTest {
  ServerWorker? _worker;

  @override
  Future<int> start(App<Object?, Object?> app, {Duration? idle}) async {
    final worker = (await ServerWorker.start(
      app,
      host: InternetAddress.loopbackIPv4,
      port: 0,
      timeouts: idle == null ? .standard : ServerTimeouts(idle: idle),
    )).valueOrNull!;
    _worker = worker;
    return worker.port;
  }

  @override
  Future<void> stop() async => _worker?.close();
}

void main() {
  runServerConformance('ServerWorker', ServerWorkerUnderTest.new);
}
