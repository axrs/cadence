/// The program of a cadence server: the supervisor and the worker roles.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_io/cadence_io.dart';

import 'from_http_request.dart';
import 'proxied_socket.dart';
import 'server_worker.dart';
import 'supervisor.dart';
import 'supervisor_proxy.dart';

/// The environment variable that tells a process that it is a worker, and its index.
const workerVariable = 'CADENCE_WORKER';

/// How the workers of `serveCadence` get their connections.
enum PortMode {
  /// The supervisor listens on the one port, and copies each connection to a worker. This is the default.
  shared,

  /// The worker `n` listens on the port + `n`. Put a load balancer in front, for example nginx or the container
  /// platform. The bytes do not go through the supervisor.
  perWorker,
}

/// Serves the app that [build] makes, in [workers] processes under one supervisor.
///
/// One program has two roles:
///
/// - **The supervisor.** The program that you start. It starts each worker with the same executable and script, and
///   the variable `CADENCE_WORKER=<n>`. It does not build the app.
/// - **A worker.** A process with `CADENCE_WORKER`. It builds its own app with [build], and serves it. It does not
///   start workers. Thus the roots, the pools and the connections are for each process.
///
/// The supervisor listens on [host] and [port], and copies each connection to a worker, in turn. Each worker
/// listens on a free loopback port, and writes `Worker <n> listening on <url>` to the standard output. The worker 0
/// also writes the route listing first. When the worker 0 is ready, the supervisor writes `Listening on <url>`. The
/// supervisor gives each worker the address of the client, so the [clientIp] strategy sees the real client. See
/// [SupervisorProxy].
///
/// With the [portMode] [PortMode.perWorker], the supervisor opens no port. The worker `n` listens on [port] + `n`
/// on [host], and the [clientIp] strategy sees the load balancer in front, or the client.
///
/// If the app does not build in the worker 0, the worker writes the issues to the standard error. Then the
/// supervisor exits with the code 78. If a worker exits later, the supervisor starts it again with a
/// [RestartBackoff]. See [Supervisor].
///
/// On `SIGINT` or `SIGTERM`, the supervisor closes the public port, stops to start workers, and sends `SIGTERM` to each worker. Each worker
/// stops with `ServerWorker.stop`: no new requests, the open requests finish, and the after-response work drains.
/// After [shutdownTimeout], the supervisor kills each worker that still runs, and exits with the code 0. Windows has
/// no `SIGTERM`, so there the supervisor stops each worker at once.
///
/// A worker also stops when its standard input ends. The supervisor holds that input, so a worker stops when the
/// supervisor ends for any reason, also after a kill.
///
/// The default [workers] is the number of processors. The [clientIp] strategy decides the address of each client.
/// Give the [args] of `main` to give them to each worker. The [timeouts] set the idle time of a kept-alive connection. The default is 60 seconds.
Future<void> serveCadence<R, D>(
  Future<Checked<App<R, D>>> Function() build, {
  Object host = 'localhost',
  int port = defaultPort,
  int? workers,
  ClientIp clientIp = const ClientIp.socket(),
  PortMode portMode = .shared,
  ServerTimeouts timeouts = .standard,
  Duration shutdownTimeout = defaultShutdownTimeout,
  List<String> args = const [],
}) async {
  final serve = _Serve<R, D>(
    build,
    host: host,
    port: port,
    workers: workers,
    clientIp: clientIp,
    portMode: portMode,
    timeouts: timeouts,
    shutdownTimeout: shutdownTimeout,
    args: args,
  );
  if (Platform.environment[workerVariable] case final role?) return serve.worker(int.tryParse(role) ?? 0);
  return serve.supervise();
}

/// The options of [serveCadence], and the steps of a worker and of the supervisor.
final class _Serve<R, D> {
  const _Serve(
    this.build, {
    required this.host,
    required this.port,
    required this.workers,
    required this.clientIp,
    required this.portMode,
    required this.timeouts,
    required this.shutdownTimeout,
    required this.args,
  });

  /// Builds the app.
  final Future<Checked<App<R, D>>> Function() build;

  /// The host of the port.
  final Object host;

  /// The port.
  final int port;

  /// The number of workers, or `null` for one worker for each processor.
  final int? workers;

  /// The source of the IP address of the client.
  final ClientIp clientIp;

  /// Whether the workers share one port through the proxy of the supervisor.
  final PortMode portMode;

  /// The timeouts of the connections.
  final ServerTimeouts timeouts;

  /// The longest time that a stop waits for the open work.
  final Duration shutdownTimeout;

  /// The arguments that the supervisor gives to each worker.
  final List<String> args;

  /// Runs the worker [index] until a signal, or until the supervisor ends. Then exits the process.
  Future<void> worker(int index) async {
    final secret = Platform.environment[workerSecretVariable];
    final started = await startWorker(
      build,
      index: index,
      host: secret == null ? host : InternetAddress.loopbackIPv4,
      port: secret == null ? port : 0,
      clientIp: clientIp,
      proxySecret: secret,
      timeouts: timeouts,
    );
    if (started case Fail(:final issues)) exit(issues.first.kind is Unavailable ? 1 : exitConfig);
    // Stop on a signal, or when the supervisor ends. The supervisor holds the standard input of the worker. Thus the
    // end of the standard input tells that the supervisor stopped, also after a kill that it cannot see.
    await Future.any([
      stopSignals().first,
      stdin.drain<void>().catchError((Object _) {}),
    ]);
    return _stopWorker(started.valueOrNull!, index);
  }

  /// Stops the [worker] of the [index], writes its open requests, and exits the process.
  Future<void> _stopWorker(ServerWorker worker, int index) async {
    final open = worker.openRequests;
    if (!await worker.stop(timeout: shutdownTimeout)) {
      stderr.writeln('The worker $index stopped work that did not finish in $shutdownTimeout.');
    }
    stdout.writeln('Worker $index stopped. Open requests at the signal: $open.');
    await stdout.flush();
    exit(0);
  }

  /// Runs the supervisor of the workers until a signal. Then exits the process with the code of the supervisor.
  Future<void> supervise() async {
    final secret = _secret();
    SupervisorProxy? proxy;
    final supervisor = _supervisorOf(
      secret,
      onReady: () {
        if (proxy case final proxy?) stdout.writeln('Listening on ${proxy.uri}');
      },
    );
    proxy = await _proxyOf(supervisor, secret);
    final code = await _untilStop(supervisor, proxy);
    await stdout.flush();
    exit(code);
  }

  /// Gives the supervisor of the workers. In the shared port mode, each worker gets the [secret] of the proxy.
  Supervisor _supervisorOf(String secret, {required void Function() onReady}) => Supervisor(
    workers: workers ?? Platform.numberOfProcessors,
    spawn: (index) => Process.start(
      Platform.resolvedExecutable,
      [...workerArguments(), ...args],
      environment: {workerVariable: '$index', if (portMode == .shared) workerSecretVariable: secret},
    ),
    onReady: onReady,
  );

  /// Binds and starts the proxy of the shared port, or gives `null` in the other port mode.
  ///
  /// If the port does not bind, writes the problem and exits the process with the code 1.
  Future<SupervisorProxy?> _proxyOf(Supervisor supervisor, String secret) async {
    if (portMode != .shared) return null;
    switch (await SupervisorProxy.bind(supervisor, secret: secret, host: host, port: port)) {
      case Fail(:final issues):
        stderr.writeln(_line(issues.first));
        exit(1);
      case Pass(:final value):
        return value..start();
    }
  }

  /// Runs the [supervisor] until it ends, or until a signal stops the [proxy] and the workers. Gives the exit code.
  Future<int> _untilStop(Supervisor supervisor, SupervisorProxy? proxy) => Future.any([
    supervisor.run(),
    stopSignals().first.then((signal) async {
      stdout.writeln('Stopping on $signal: ${supervisor.running.length} workers.');
      await proxy?.close();
      if (!await supervisor.stop(timeout: shutdownTimeout)) {
        stderr.writeln('The supervisor killed the workers that did not stop in $shutdownTimeout.');
      }
      stdout.writeln('Stopped.');
      return 0;
    }),
  ]);
}

/// Makes a secret of 32 hexadecimal digits for the first line of the connections to the workers.
String _secret() {
  final random = Random.secure();
  return [for (var i = 0; i < 16; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
}

/// Gives the arguments that start this program again: the options of the VM and the script, or nothing for a
/// compiled executable.
List<String> workerArguments() {
  if (const bool.fromEnvironment('dart.vm.product')) return const [];
  final vm = Platform.executableArguments;
  return [
    ...vm,
    if (Platform.packageConfig case final config? when !vm.any((option) => option.startsWith('--packages')))
      '--packages=$config',
    Platform.script.toFilePath(),
  ];
}

/// Starts the role of the worker with the [index]: builds the app with [build], and serves it.
///
/// If the app does not build, writes each issue to [err], and gives a `Fail` with the issues. If the port does not
/// open, writes the reason to [err], and gives a `Fail` with `Unavailable`. Otherwise serves the app, and gives the
/// worker. The defaults of [out] and [err] are the standard output and the standard error. This function does not
/// throw.
///
/// If you give [proxySecret], the worker gets its connections from a [SupervisorProxy], and listens on [port].
/// Otherwise the worker listens on [port] + [index], or on a free port if [port] is `0`. The [timeouts] set the idle
/// time of a kept-alive connection.
Future<Checked<ServerWorker>> startWorker<R, D>(
  Future<Checked<App<R, D>>> Function() build, {
  required int index,
  Object host = 'localhost',
  int port = defaultPort,
  ClientIp clientIp = const ClientIp.socket(),
  String? proxySecret,
  ServerTimeouts timeouts = .standard,
  StringSink? out,
  StringSink? err,
}) async {
  final output = out ?? stdout;
  final errors = err ?? stderr;
  final built = await buildForRuntime(build, runtime: serverSource, err: errors);
  if (built case Fail(:final issues)) return Fail(issues);
  final app = built.valueOrNull!;
  if (index == 0) {
    output
      ..writeln(app.describe())
      ..writeln();
  }
  final started = await ServerWorker.start(
    app,
    host: host,
    port: port == 0 || proxySecret != null ? port : port + index,
    clientIp: clientIp,
    proxySecret: proxySecret,
    timeouts: timeouts,
  );
  _reportStart(started, index: index, out: output, err: errors);
  return started;
}

/// Writes the address of the [started] worker of the [index] to [out], or its problem to [err].
void _reportStart(
  Checked<ServerWorker> started, {
  required int index,
  required StringSink out,
  required StringSink err,
}) {
  switch (started) {
    case Fail(:final issues):
      err.writeln(_line(issues.first));
    case Pass(value: final worker):
      out.writeln('Worker $index listening on ${worker.uri}');
  }
}

String _line(Issue issue) => '  - ${issue.describe()}';
