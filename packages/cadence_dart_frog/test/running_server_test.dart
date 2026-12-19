import 'dart:io';

import 'package:cadence/cadence.dart' as cadence;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_dart_frog/cadence_dart_frog.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:dart_frog/dart_frog.dart' show HandlerUse;

/// Serves the app with a `CadenceHost` on a free port of the loopback address.
///
/// The steps are the steps of `CadenceHost.run`: `start`, then `CadenceHost.serve`. The runner gives the `Fail` of
/// `start`, and then does not serve. `run` serves also after a `Fail`, and each request gets `503`.
///
/// `CadenceHost.serve` makes the server, not the `serve` function of dart_frog. Thus the suite runs each group, also
/// the idle time and the write time.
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
    final served = await host.serve(
      cadenceApp.use(host.provider),
      .loopbackIPv4,
      0,
      timeouts: options.timeouts,
    );
    return served.map((server) => (_server = server).port);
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
  // dart_frog cannot upgrade a socket.
  final groups = {...ServerGroup.values}..remove(ServerGroup.sockets);
  runServerConformance('dart_frog', DartFrogServerUnderTest.new, groups: groups);
}
