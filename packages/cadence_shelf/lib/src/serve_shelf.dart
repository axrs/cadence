/// The local server of an app: build, list the routes, and serve.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:shelf/shelf.dart' as shelf;

import 'from_shelf.dart';
import 'handle_http_request.dart';
import 'to_shelf.dart';

/// A running server of an app.
final class CadenceShelfServer implements RunningServer {
  CadenceShelfServer._(
    this.server,
    this.afterResponse,
    shelf.Handler handler, {
    this.jobs,
    this.relay,
    this.adminServer,
    shelf.Handler? adminHandler,
    this.onError,
    TrackedServerSocket? connections,
    TrackedServerSocket? adminConnections,
    this.unreadWait = GuardedBody.defaultUnreadWait,
    // `_closeSockets` closes the sockets in `stop`.
    // ignore: dispose-class-fields
  }) : _sockets = [?connections, ?adminConnections],
       uri = _uriOf(server),
       adminUri = adminServer == null ? null : _uriOf(adminServer) {
    _listen(server, handler, connections);
    if (adminServer case final admin?) _listen(admin, adminHandler!, adminConnections);
  }

  static Uri _uriOf(HttpServer server) => serverUri(server.address, server.port);

  void _listen(HttpServer server, shelf.Handler handler, TrackedServerSocket? connections) => server.listen(
    (request) => _open.track(
      handleHttpRequest(handler, request, unreadWait: unreadWait, onError: onError, connections: connections),
    ),
  );

  final OpenRequests _open = OpenRequests();

  /// The longest time that the server waits for the rest of a body that the app did not read.
  final Duration unreadWait;

  final List<TrackedServerSocket> _sockets;

  /// Closes the sockets of the servers. `HttpServer.close` does not close a socket that `HttpServer.listenOn` got.
  Future<void> _closeSockets() => TrackedServerSocket.closeAll(_sockets);

  /// Gets each error that a handler throws outside the engine, with its stack trace.
  final void Function(Object error, StackTrace stackTrace)? onError;

  /// The `dart:io` server.
  final HttpServer server;

  /// The `dart:io` server of the admin routes, or `null` if the admin routes use the port of [server].
  final HttpServer? adminServer;

  /// The address of the admin server, for example `http://127.0.0.1:8081`, or `null` if there is no admin server.
  final Uri? adminUri;

  /// The queue of the after-response work of the requests.
  @override
  final AfterResponseQueue afterResponse;

  /// The workers and the scheduler of the jobs, or `null` if the server does not run the jobs.
  final JobWorkers<Object?, Object?>? jobs;

  /// The outbox relay, or `null` if the server does not run the relay.
  final RelayWorker<Object?, Object?>? relay;

  /// The address of the server, for example `http://127.0.0.1:8080`. The host is the bound address. It stays the same after [stop].
  final Uri uri;

  /// The port of the server, for example `8080`. If the server got port 0, this is the port that it opened.
  int get port => uri.port;

  /// The number of requests that the server did not answer yet.
  @override
  int get openRequests => _open.count;

  /// Stops the server, the [jobs] and the [relay] at once, and does not wait for the requests that are open.
  ///
  /// An outbox entry that the relay did not deliver keeps its lease. A relay claims it again after the lease.
  Future<void> close() async {
    await jobs?.stop(timeout: .zero);
    await relay?.stop(timeout: .zero);
    await server.close(force: true);
    await adminServer?.close(force: true);
    await _closeSockets();
  }

  /// Stops the server, and lets the work that started finish in [timeout] at most.
  ///
  /// The steps are:
  ///
  /// 1. Stop the new connections.
  /// 2. Wait for the requests that are open.
  /// 3. Wait for the after-response work, also the work of the requests in step 2.
  /// 4. Stop the [jobs] and the [relay], and wait for the attempts and the batch that started.
  /// 5. Close all connections.
  ///
  /// Gives `true` if all work finished before the limit. Gives `false` if the server stopped work that did not
  /// finish. This method does not throw.
  @override
  Future<bool> stop({Duration timeout = defaultShutdownTimeout}) async {
    final deadline = StopDeadline(timeout);
    final closing = server.close();
    final adminClosing = adminServer?.close();
    final sockets = _closeSockets();
    // If the requests do not finish in the time, do not wait for the after-response work.
    final drained = await deadline.wait(_open.done) && await deadline.wait(afterResponse.drain);
    final stopped = await deadline.stopWorkers(jobs: jobs, relay: relay);
    await server.close(force: true);
    await adminServer?.close(force: true);
    await closing.catchError((Object _) {});
    await adminClosing?.catchError((Object _) {});
    await sockets;
    return drained && stopped;
  }

  @override
  String toString() => 'CadenceShelfServer($uri)';
}

/// Builds the app with [build], writes its route listing to [out], and serves it on [host] and [port].
///
/// If [build] gives a `Fail` or throws, writes each issue to [err], and gives a `Fail` with the issues. Then the
/// port does not open. If the port does not open, the result is a `Fail` with `Unavailable`. The default [out] is
/// the standard output, and the default [err] is the standard error. This function does not throw.
///
/// The [host] is `localhost`, an `InternetAddress`, or a name or an address as text. The server binds the address
/// that `bindAddress` gives, for example `127.0.0.1` for `localhost`, and writes that address to [out].
///
/// The [clientIp] strategy decides the address of each client, and [out] gets a line with the strategy.
///
/// If a handler throws outside the engine, for example in a shelf middleware, [err] gets the error and its stack
/// trace. The client gets a `500`.
///
/// If [jobs] is `true`, the server also runs the jobs of the app with `JobWorkers`, and [out] gets a line with the
/// queues. The workers write the issues of each failure to [err].
///
/// If you give [relay], the server also runs an `OutboxRelay` with these options. The relay writes a line to [out] for
/// each batch with entries, and writes the issues of each failure to [err]. If the app has no outbox or no unit of
/// work, the result is a `Fail`, and the port does not open. The app can have the built-in job
/// `cadence.outbox_relay`. If [jobs] is `true`, that job then delivers the entries. The server runs no second relay.
///
/// If you give [adminPort], the server also listens on that port on the same [host]. The admin port serves only the
/// paths that start with [adminPrefix], for example the routes of `adminRoutes`. The main port gives `404` for these
/// paths, also after a path version such as `/v1/_admin`. Thus a firewall can keep the admin port private. If the
/// admin port does not open, the result is a `Fail` with `Unavailable`.
///
/// The [timeouts] set the idle time of a kept-alive connection. The default is 60 seconds.
Future<Checked<CadenceShelfServer>> startShelf<R, D>(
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
}) => _ShelfStart<R, D>(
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

/// Builds the app with [build], writes its route listing, and serves it on [host] and [port].
///
/// If the app does not build, writes each issue to the standard error, and stops the process with the exit code
/// 78 ([exitConfig]). The port does not open. If the port does not open, stops the process with the exit code 1.
///
/// On `SIGINT` or `SIGTERM`, stops the server with `CadenceShelfServer.stop` and the [shutdownTimeout], then stops the
/// process with the exit code 0. Windows has no `SIGTERM`, so there only `SIGINT` (Ctrl+C) stops the server.
///
/// The [clientIp] strategy decides the address of each client. The default trusts no header. If [jobs] is `true`,
/// the server also runs the workers and the scheduler of the jobs of the app. If you give [relay], the server also
/// runs the outbox relay of the app with these options. If you give [adminPort], the paths that start with
/// [adminPrefix] are served only on that port. The [timeouts] set the idle time of a kept-alive connection. The default is 60 seconds. See `startShelf`.
Future<void> serveShelf<R, D>(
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
  final CadenceShelfServer server;
  switch (await startShelf(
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

/// The options of one start of a Shelf server, and the steps of the start.
final class _ShelfStart<R, D> {
  const _ShelfStart(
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
  Future<Checked<CadenceShelfServer>> run() async {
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
      (await buildForRuntime(build, runtime: shelfSource, err: err)).andThen(
        (app) => relayWorkerOf(app, relay: relay, jobs: jobs, out: out, err: err).map((worker) => (app, worker)),
      );

  /// Gives `true` if the [path] is an admin route of the [app].
  bool _isAdmin(App<R, D> app, String path) => isAdminPath(app, adminPrefix, path);

  /// Starts the [workers] and the [relayWorker], and writes the start lines of the [running] server.
  void _announce(
    CadenceShelfServer running, {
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
  Future<CadenceShelfServer> _running(
    App<R, D> app,
    (TrackedServerSocket, TrackedServerSocket?) sockets, {
    required JobWorkers<R, D>? workers,
    required RelayWorker<R, D>? relayWorker,
  }) async {
    final (connections, adminConnections) = sockets;
    final server = _listen(connections);
    final adminServer = adminConnections == null ? null : _listen(adminConnections);
    final queue = AfterResponseQueue();
    final handler = toShelf(app, afterResponse: queue, clientIp: clientIp);
    bool isAdmin(shelf.Request request) => _isAdmin(app, request.requestedUri.path);
    return CadenceShelfServer._(
      server,
      queue,
      adminServer == null ? handler : (request) => isAdmin(request) ? shelf.Response.notFound(null) : handler(request),
      jobs: workers,
      relay: relayWorker,
      adminServer: adminServer,
      adminHandler: (request) => isAdmin(request) ? handler(request) : shelf.Response.notFound(null),
      onError: _onError,
      connections: connections,
      adminConnections: adminConnections,
      unreadWait: app.unreadBodyWait,
    );
  }

  /// Listens on the tracked [sockets]. Then the server can close the connection of a client that does not read.
  HttpServer _listen(TrackedServerSocket sockets) {
    final server = HttpServer.listenOn(sockets);
    timeouts.applyTo(server);
    return server;
  }

  /// Writes the [error] of a request outside the engine, and its [stackTrace].
  void _onError(Object error, StackTrace stackTrace) => err
    ..writeln('A request failed outside the engine: $error')
    ..writeln(stackTrace);
}
