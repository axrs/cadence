import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_server/cadence_server.dart';
import 'package:cadence_test/cadence_test.dart';

/// Starts the app with `ServerWorker.start` on a free port of the loopback address.
///
/// `cadence_server` runs no job workers and no outbox relay, so the suite does not run the groups of the workers.
final class ServerWorkerUnderTest implements ServerUnderTest {
  ServerWorker? _worker;

  @override
  Future<Checked<int>> start(App<Object?, Object?> app, ServerStart options) async {
    final started = await ServerWorker.start(
      app,
      host: InternetAddress.loopbackIPv4,
      port: 0,
      timeouts: options.timeouts,
    );
    _worker = started.valueOrNull;
    return started.map((worker) => worker.port);
  }

  @override
  RunningServer get running => _worker!;

  @override
  JobWorkers<Object?, Object?>? get jobs => null;

  @override
  RelayWorker<Object?, Object?>? get relay => null;

  @override
  Future<void> close() async => _worker?.close();
}

void main() {
  runServerConformance(
    'ServerWorker',
    ServerWorkerUnderTest.new,
    groups: {.bodyTimeout, .idleTimeout, .writeTimeout, .stop, .sockets},
  );
}
