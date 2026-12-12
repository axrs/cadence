/// The steps of the start of a server of `dart:io` that serves a cadence app on a main port and an admin port.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'bind_address.dart';
import 'client_ip.dart';
import 'graceful_stop.dart';
import 'runtime_start.dart';
import 'server_timeouts.dart';
import 'tracked_server_socket.dart';

/// A running server that listens on a main port, and on an admin port if it has one.
abstract interface class ListeningServer implements RunningServer {
  /// The address of the main port, for example `http://localhost:8080`.
  Uri get uri;

  /// The address of the admin port, or `null` if the server has no admin port.
  Uri? get adminUri;
}

/// The options of one start of a server, the same for each runtime.
final class ServerOptions {
  /// Makes the options. If [out] or [err] is `null`, the start uses the standard output or the standard error.
  ServerOptions({
    this.host = 'localhost',
    this.port = defaultPort,
    this.clientIp = const ClientIp.socket(),
    this.jobs = false,
    this.relay,
    this.adminPort,
    this.adminPrefix = '/_admin',
    this.timeouts = .standard,
    StringSink? out,
    StringSink? err,
  }) : out = out ?? stdout,
       err = err ?? stderr;

  /// The host of the main port.
  final Object host;

  /// The main port.
  final int port;

  /// The source of the IP address of the client.
  final ClientIp clientIp;

  /// Whether the server runs the jobs.
  final bool jobs;

  /// The options of the outbox relay, or `null`.
  final RelayOptions? relay;

  /// The admin port, or `null`.
  final int? adminPort;

  /// The prefix of the admin routes.
  final String adminPrefix;

  /// The timeouts of the connections.
  final ServerTimeouts timeouts;

  /// Gets the route listing and the start lines.
  final StringSink out;

  /// Gets the problems.
  final StringSink err;
}

/// The bound sockets and the workers that the start gives to the serve step of a runtime.
typedef ServerParts<R, D> = ({
  TrackedServerSocket connections,
  TrackedServerSocket? adminConnections,
  JobWorkers<R, D>? jobs,
  RelayWorker<R, D>? relay,
});

/// Starts a server of the [runtime], for example `shelf`, with the [options].
///
/// The steps are:
///
/// 1. Build the app with [build], and make its outbox relay worker.
/// 2. Write the route listing of the app.
/// 3. Bind the main port and the admin port.
/// 4. Serve the app with [serve], the step of the runtime.
/// 5. Start the workers, and write the start lines.
///
/// If the build fails, or a port cannot bind, gives a `Fail`. This function does not throw.
Future<Checked<S>> startServer<R, D, S extends ListeningServer>(
  Future<Checked<App<R, D>>> Function() build, {
  required String runtime,
  required ServerOptions options,
  required Future<S> Function(App<R, D> app, ServerParts<R, D> parts) serve,
}) async {
  final built = await _built(build, runtime, options);
  if (built case Fail(:final issues)) return Fail(issues);
  final (app, relay) = built.valueOrNull!;
  options.out
    ..writeln(app.describe())
    ..writeln();
  final bound = await bindPorts(options.host, port: options.port, adminPort: options.adminPort, err: options.err);
  if (bound case Fail(:final issues)) return Fail(issues);
  final (connections, adminConnections) = bound.valueOrNull!;
  final jobs = jobWorkersOf(app, jobs: options.jobs, err: options.err);
  final parts = (connections: connections, adminConnections: adminConnections, jobs: jobs, relay: relay);
  return Pass(_announced(options, parts, await serve(app, parts)));
}

/// Serves the server that [started] gives until the process gets `SIGINT` or `SIGTERM`.
///
/// If the start failed, stops the process. The exit code is 1 if a port did not open, and 78 ([exitConfig]) if the
/// app did not build. After a stop signal, stops the server with the [shutdownTimeout], and stops the process with
/// the exit code 0.
Future<void> serveStarted(
  Future<Checked<RunningServer>> started, {
  Duration shutdownTimeout = defaultShutdownTimeout,
}) async {
  switch (await started) {
    case Fail(:final issues) when issues.first.kind is Unavailable:
      exit(1);
    case Fail():
      exit(exitConfig);
    case Pass(:final value):
      await serveUntilStopped(value, shutdownTimeout: shutdownTimeout);
  }
}

/// Builds the app, and gives it with its outbox relay worker, or `null` if the app has no relay worker.
Future<Checked<(App<R, D>, RelayWorker<R, D>?)>> _built<R, D>(
  Future<Checked<App<R, D>>> Function() build,
  String runtime,
  ServerOptions options,
) async => (await buildForRuntime(build, runtime: runtime, err: options.err)).andThen(
  (app) => relayWorkerOf(
    app,
    relay: options.relay,
    jobs: options.jobs,
    out: options.out,
    err: options.err,
  ).map((worker) => (app, worker)),
);

/// Starts the workers of the [parts], writes the start lines of the [running] server, and gives the server.
S _announced<S extends ListeningServer>(ServerOptions options, ServerParts<Object?, Object?> parts, S running) {
  final out = options.out..writeln('Client IP: ${options.clientIp}');
  startJobWorkers(parts.jobs, out: out);
  startRelayWorker(parts.relay, relay: options.relay, out: out);
  if (running.adminUri case final adminUri?) out.writeln('Admin routes on ${adminUri.resolve(options.adminPrefix)}');
  out.writeln('Listening on ${running.uri}');
  return running;
}
