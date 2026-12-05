/// The start and the graceful stop of a cadence app on relic.
library;

import 'dart:async';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:relic/relic.dart' as relic;

import 'from_relic.dart';
import 'to_relic.dart';

/// A cadence app that relic serves. [startRelic] makes it.
final class CadenceRelicServer implements RunningServer {
  CadenceRelicServer._(
    this._relicApp,
    this.uri,
    this.afterResponse, {
    relic.RelicApp? adminApp,
    this.adminUri,
    this.jobs,
    this.relay,
    List<TrackedServerSocket> sockets = const [],
  }) : _adminApp = adminApp,
       _sockets = sockets;

  final List<TrackedServerSocket> _sockets;

  /// Closes the sockets of the servers. `HttpServer.close` does not close a socket that `HttpServer.listenOn` got.
  Future<void> _closeSockets() => TrackedServerSocket.closeAll(_sockets);

  final relic.RelicApp _relicApp;

  final relic.RelicApp? _adminApp;

  final OpenRequests _open = OpenRequests();

  /// The address of the server, for example `http://127.0.0.1:8080`.
  final Uri uri;

  /// The port of the server, for example `8080`. If the server got port 0, this is the port that it opened.
  int get port => uri.port;

  /// The address of the admin server, for example `http://127.0.0.1:8081`, or `null` if there is no admin server.
  final Uri? adminUri;

  /// The queue of the after-response work of the requests.
  @override
  final AfterResponseQueue afterResponse;

  /// The workers and the scheduler of the jobs, or `null` if the server does not run the jobs.
  final JobWorkers<Object?, Object?>? jobs;

  /// The outbox relay, or `null` if the server does not run the relay.
  final RelayWorker<Object?, Object?>? relay;

  /// The number of requests that started and did not get their response.
  @override
  int get openRequests => _open.count;

  /// Stops the server, the [jobs] and the [relay] at once. Open requests and after-response work do not finish.
  ///
  /// An outbox entry that the relay did not deliver keeps its lease. A relay claims it again after the lease.
  Future<void> close() async {
    await jobs?.stop(timeout: .zero);
    await relay?.stop(timeout: .zero);
    await _relicApp.close(force: true);
    await _adminApp?.close(force: true);
    await _closeSockets();
  }

  /// Stops the server, and lets the open work finish:
  ///
  /// 1. The server stops to accept connections.
  /// 2. The open requests get their responses.
  /// 3. The after-response work of the requests finishes.
  /// 4. The [jobs] and the [relay] stop, and the attempts and the batch that started finish.
  ///
  /// The steps share the [timeout]. If the work does not finish in the time, the server stops it and the result is
  /// `false`. Else the result is `true`. This method does not throw.
  @override
  Future<bool> stop({Duration timeout = defaultShutdownTimeout}) async {
    final deadline = StopDeadline(timeout);
    final closed = await _closeWithGrace(deadline.left);
    final answered = _open.count == 0;
    final drained = await deadline.wait(afterResponse.drain);
    final stopped = await deadline.stopWorkers(jobs: jobs, relay: relay);
    return closed && answered && drained && stopped;
  }

  /// Closes the servers and their sockets. Relic waits for the open requests for [grace] at most.
  ///
  /// Gives `false` if a close failed. This method does not throw.
  Future<bool> _closeWithGrace(Duration grace) async {
    try {
      await Future.wait([_relicApp.close(grace: grace), ?_adminApp?.close(grace: grace), _closeSockets()]);
      return true;
    } on Object {
      return false;
    }
  }

  /// Counts [handler] in [openRequests] while it runs.
  relic.Handler _counted(relic.Handler handler) =>
      (request) => _open.track(Future.sync(() => handler(request)));

  @override
  String toString() => 'CadenceRelicServer($uri)';
}

/// Builds the app with [build] and serves it with relic on [host] and [port].
///
/// The function writes the route listing of the app and the address of the server to [out] (the default is the
/// standard output). If the build fails or throws, it writes each issue to [err] (the default is the standard
/// error), opens no port, and gives the `Fail`. If the port does not open, it gives a `Fail` with `Unavailable`.
///
/// The [host] is `localhost`, an `InternetAddress`, or a name or an address as text. The server binds the address
/// that `bindAddress` gives, for example `127.0.0.1` for `localhost`, and writes that address to [out]. Give the port
/// `0` to use a free port.
///
/// The [clientIp] strategy decides the address of the client and whether the client used HTTPS. The default trusts
/// no header. Behind a load balancer, use `ClientIp.fromForwarded(trustedHops: 1)`.
///
/// If [jobs] is `true`, the server also runs the jobs of the app with `JobWorkers`, and [out] gets a line with the
/// queues. The workers write the issues of each failure to [err].
///
/// If you give [relay], the server also runs an `OutboxRelay` with these options. If the app has no outbox, the
/// result is a `Fail`, and the port does not open. The app can have the built-in job
/// `cadence.outbox_relay`. If [jobs] is `true`, that job then delivers the entries. The server runs no second relay.
///
/// If you give [adminPort], the server also listens on that port on the same [host]. The admin port serves only the
/// paths that start with [adminPrefix]. The main port gives `404` for these paths, also after a path version such as
/// `/v1/_admin`. If the admin port does not open,
/// the result is a `Fail` with `Unavailable`. This function does not throw.
///
/// The [timeouts] set the idle time of a kept-alive connection. The default is 60 seconds.
Future<Checked<CadenceRelicServer>> startRelic<R, D>(
  Future<Checked<App<R, D>>> Function() build, {
  Object host = 'localhost',
  int port = defaultPort,
  ClientIp clientIp = const ClientIp.socket(),
  bool jobs = false,
  RelayOptions? relay,
  int? adminPort,
  String adminPrefix = '/_admin',
  ServerTimeouts timeouts = .standard,
  StringSink? out,
  StringSink? err,
}) => _RelicStart<R, D>(
  build,
  host: host,
  port: port,
  clientIp: clientIp,
  jobs: jobs,
  relay: relay,
  adminPort: adminPort,
  adminPrefix: adminPrefix,
  timeouts: timeouts,
  out: out ?? stdout,
  err: err ?? stderr,
).run();

/// Serves the app of [build] with relic until the process gets `SIGINT` or `SIGTERM`.
///
/// ```dart
/// Future<void> main() => serveRelic(() async => buildShopApp(await localRoot()), port: 8080);
/// ```
///
/// The function starts the server with [startRelic], with the [clientIp], the [jobs], the [relay], the [adminPort]
/// and the [adminPrefix]. On a stop signal, it stops the server with `CadenceRelicServer.stop`, and lets the open
/// work finish for [shutdownTimeout] at most. Then the process exits. The [timeouts] set the idle time of a kept-alive connection. The default is 60 seconds.
///
/// The exit code is:
///
/// - `0` after a stop signal.
/// - `78` if the app does not build.
/// - `1` if the port does not open.
Future<void> serveRelic<R, D>(
  Future<Checked<App<R, D>>> Function() build, {
  Object host = 'localhost',
  int port = defaultPort,
  ClientIp clientIp = const ClientIp.socket(),
  bool jobs = false,
  RelayOptions? relay,
  int? adminPort,
  String adminPrefix = '/_admin',
  ServerTimeouts timeouts = .standard,
  Duration shutdownTimeout = defaultShutdownTimeout,
}) async {
  final CadenceRelicServer server;
  switch (await startRelic(
    build,
    host: host,
    port: port,
    clientIp: clientIp,
    jobs: jobs,
    relay: relay,
    adminPort: adminPort,
    adminPrefix: adminPrefix,
    timeouts: timeouts,
  )) {
    case Fail(:final issues) when issues.first.kind is Unavailable:
      exit(1);
    case Fail():
      exit(exitConfig);
    case Pass(:final value):
      server = value;
  }
  await serveUntilStopped(server, shutdownTimeout: shutdownTimeout);
}

/// The relic adapter of a `dart:io` server on [socket], with the idle time of [timeouts].
relic.IOAdapter _adapterOf(ServerSocket socket, ServerTimeouts timeouts) =>
    relic.IOAdapter(HttpServer.listenOn(socket)..idleTimeout = timeouts.idle);

/// The options of one start of a Relic server, and the steps of the start.
final class _RelicStart<R, D> {
  const _RelicStart(
    this.build, {
    required this.host,
    required this.port,
    required this.clientIp,
    required this.jobs,
    required this.relay,
    required this.adminPort,
    required this.adminPrefix,
    required this.timeouts,
    required this.out,
    required this.err,
  });

  /// Builds the app.
  final Future<Checked<App<R, D>>> Function() build;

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

  /// Builds the app, binds the ports, serves the app, and writes the start lines.
  Future<Checked<CadenceRelicServer>> run() async {
    final built = await _built();
    if (built case Fail(:final issues)) return Fail(issues);
    final (app, relayWorker) = built.valueOrNull!;
    out
      ..writeln(app.describe())
      ..writeln();
    final bound = await bindPorts(host, port: port, adminPort: adminPort, err: err);
    if (bound case Fail(:final issues)) return Fail(issues);
    final workers = jobWorkersOf(app, jobs: jobs, err: err);
    final running = await _running(app, bound.valueOrNull!, workers: workers, relayWorker: relayWorker);
    _announce(running, workers: workers, relayWorker: relayWorker);
    return Pass(running);
  }

  /// Builds the app, and gives it with its outbox relay worker, or `null` if the app has no relay worker.
  Future<Checked<(App<R, D>, RelayWorker<R, D>?)>> _built() async =>
      (await buildForRuntime(build, runtime: relicSource, err: err)).andThen(
        (app) => relayWorkerOf(app, relay: relay, jobs: jobs, out: out, err: err).map((worker) => (app, worker)),
      );

  /// Gives `true` if the [path] is an admin route of the [app].
  bool _isAdmin(App<R, D> app, String path) => isAdminPath(app, adminPrefix, path);

  /// Starts the [workers] and the [relayWorker], and writes the start lines of the [running] server.
  void _announce(
    CadenceRelicServer running, {
    required JobWorkers<R, D>? workers,
    required RelayWorker<R, D>? relayWorker,
  }) {
    out.writeln('Client IP: $clientIp');
    startJobWorkers(workers, out: out);
    startRelayWorker(relayWorker, relay: relay, out: out);
    if (running.adminUri case final adminUri?) out.writeln('Admin routes on ${adminUri.resolve(adminPrefix)}');
    out.writeln('Listening on ${running.uri}');
  }

  /// Serves the [app] on the [sockets], with the [workers] and the [relayWorker].
  Future<CadenceRelicServer> _running(
    App<R, D> app,
    (TrackedServerSocket, TrackedServerSocket?) sockets, {
    required JobWorkers<R, D>? workers,
    required RelayWorker<R, D>? relayWorker,
  }) async {
    final (connections, adminConnections) = sockets;
    final relicApp = relic.RelicApp();
    // Listen on a tracked socket. Then the server can close the connection of a client that does not read.
    final server = await relicApp.run(() => _adapterOf(connections, timeouts));
    final adminApp = adminConnections == null ? null : relic.RelicApp();
    final adminServer = switch ((adminApp, adminConnections)) {
      (final admin?, final socket?) => await admin.run(() => _adapterOf(socket, timeouts)),
      _ => null,
    };
    final running = CadenceRelicServer._(
      relicApp,
      serverUri(connections.address, server.port),
      AfterResponseQueue(),
      adminApp: adminApp,
      adminUri: adminServer == null ? null : serverUri(connections.address, adminServer.port),
      jobs: workers,
      relay: relayWorker,
      sockets: [connections, ?adminConnections],
    );
    return _routed(app, running, sockets);
  }

  /// Gives the requests of the main port and of the admin port of the [running] server to the [app].
  CadenceRelicServer _routed(
    App<R, D> app,
    CadenceRelicServer running,
    (TrackedServerSocket, TrackedServerSocket?) sockets,
  ) {
    final (connections, adminConnections) = sockets;
    final queue = running.afterResponse;
    final handler = toRelic(app, afterResponse: queue, clientIp: clientIp, connections: connections);
    final adminHandler = toRelic(app, afterResponse: queue, clientIp: clientIp, connections: adminConnections);
    bool isAdmin(relic.Request request) => _isAdmin(app, request.url.path);
    running._relicApp.fallback = running._counted(
      running._adminApp == null
          ? handler
          : (request) => isAdmin(request) ? relic.Response.notFound() : handler(request),
    );
    running._adminApp?.fallback = running._counted(
      (request) => isAdmin(request) ? adminHandler(request) : relic.Response.notFound(),
    );
    return running;
  }
}
