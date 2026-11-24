import 'dart:io';

import 'package:cadence/cadence.dart' as cadence;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_dart_frog/cadence_dart_frog.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:dart_frog/dart_frog.dart';

/// Serves the app with a `CadenceHost` and the `serve` of dart_frog on a free port of the loopback address.
///
/// The steps are the steps of `CadenceHost.run`: `start`, then `serve`. The runner gives the `Fail` of `start`, and
/// then does not serve. `run` serves also after a `Fail`, and each request gets `503`.
///
/// dart_frog makes the server, so cadence does not control the idle time or the write time. The suite does not run
/// the groups of these limits.
final class DartFrogServerUnderTest implements ServerUnderTest {
  CadenceHost<Object?, Object?>? _host;

  HttpServer? _server;

  @override
  Future<Checked<int>> start(cadence.App<Object?, Object?> app, ServerStart options) async {
    final host = _host = CadenceHost<Object?, Object?>(
      () => Pass(app),
      jobs: options.jobs,
      relay: options.relay,
      out: options.out,
      err: options.err,
    );
    if (await host.start() case Fail(:final issues)) return Fail(issues);
    final server = _server = await serve(cadenceApp.use(host.provider), InternetAddress.loopbackIPv4, 0);
    return Pass(server.port);
  }

  @override
  RunningServer get running => _StoppedServer(_host!, _server!);

  @override
  cadence.JobWorkers<Object?, Object?>? get jobs => _host?.workers;

  @override
  cadence.RelayWorker<Object?, Object?>? get relay => _host?.relayWorker;

  @override
  Future<void> close() async {
    await _host?.workers?.stop(timeout: .zero);
    await _host?.relayWorker?.stop(timeout: .zero);
    await _server?.close(force: true);
  }
}

/// The stop of `CadenceHost.run` after a signal: the server takes no new connection, the open work of the [host]
/// finishes, and then the server closes.
final class _StoppedServer implements RunningServer {
  const _StoppedServer(this.host, this.server);

  final CadenceHost<Object?, Object?> host;

  final HttpServer server;

  @override
  int get openRequests => host.openRequests;

  @override
  cadence.AfterResponseQueue get afterResponse => host.afterResponse;

  @override
  Future<bool> stop({Duration timeout = defaultShutdownTimeout}) async {
    final closing = server.close();
    final finished = await host.stop(timeout: timeout);
    await server.close(force: true);
    await closing.catchError((Object _) {});
    return finished;
  }
}

void main() {
  runServerConformance(
    'dart_frog',
    DartFrogServerUnderTest.new,
    groups: {.bodyTimeout, .stop, .jobWorkers, .relayWorker},
  );
}
