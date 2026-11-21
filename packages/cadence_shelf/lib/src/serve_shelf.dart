/// The local server of an app: build, list the routes, and serve.
library;

import 'dart:async';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:shelf/shelf.dart' as shelf;

import 'handle_http_request.dart';
import 'to_shelf.dart';

/// The exit code for an error in the configuration: `EX_CONFIG` of `sysexits.h`.
const exitConfig = 78;

/// The default limit of the time to stop: [ShelfServer.stop] waits this long at most.
const defaultShutdownTimeout = Duration(seconds: 10);

/// A running server of an app.
final class ShelfServer {
  ShelfServer._(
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
  }) : _sockets = [?connections, ?adminConnections],
       url = _urlOf(server),
       adminUrl = adminServer == null ? null : _urlOf(adminServer) {
    _listen(server, handler, connections);
    if (adminServer case final admin?) _listen(admin, adminHandler!, adminConnections);
  }

  static Uri _urlOf(HttpServer server) => .new(scheme: 'http', host: server.address.host, port: server.port);

  void _listen(HttpServer server, shelf.Handler handler, TrackedServerSocket? connections) => server.listen((request) {
    late final Future<void> answer;
    answer = handleHttpRequest(
      request,
      handler,
      unreadWait: unreadWait,
      onError: onError,
      connections: connections,
    ).whenComplete(() => _open.remove(answer));
    _open.add(answer);
  });

  final Set<Future<void>> _open = {};

  /// The longest time that the server waits for the rest of a body that the app did not read.
  final Duration unreadWait;

  final List<TrackedServerSocket> _sockets;

  /// Closes the sockets of the servers. `HttpServer.close` does not close a socket that `HttpServer.listenOn` got.
  Future<void> _closeSockets() async {
    for (final socket in _sockets) {
      try {
        await socket.close();
      } on Object {
        // The socket is already closed.
      }
    }
  }

  /// Gets each error that a handler throws outside the engine, with its stack trace.
  final void Function(Object error, StackTrace stackTrace)? onError;

  /// The `dart:io` server.
  final HttpServer server;

  /// The `dart:io` server of the admin routes, or `null` if the admin routes use the port of [server].
  final HttpServer? adminServer;

  /// The address of the admin server, for example `http://localhost:8081`, or `null` if there is no admin server.
  final Uri? adminUrl;

  /// The queue of the after-response work of the requests.
  final AfterResponseQueue afterResponse;

  /// The workers and the scheduler of the jobs, or `null` if the server does not run the jobs.
  final JobWorkers<Object?, Object?>? jobs;

  /// The outbox relay, or `null` if the server does not run the relay.
  final RelayWorker<Object?, Object?>? relay;

  /// The address of the server, for example `http://localhost:8080`. It stays the same after [stop].
  final Uri url;

  /// The port of the server, for example `8080`. If the server got port 0, this is the port that it opened.
  int get port => url.port;

  /// The number of requests that the server did not answer yet.
  int get openRequests => _open.length;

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
  Future<bool> stop({Duration timeout = defaultShutdownTimeout}) async {
    final watch = Stopwatch()..start();
    Duration left() => timeout - watch.elapsed;
    var finished = true;
    Future<void> wait(Future<void> Function() step) async {
      if (!finished) return;
      try {
        await step().timeout(left() < .zero ? .zero : left());
      } on Object {
        finished = false;
      }
    }

    final closing = server.close();
    final adminClosing = adminServer?.close();
    final sockets = _closeSockets();
    await wait(() async {
      while (_open.isNotEmpty) {
        await Future.wait([..._open]);
      }
    });
    await wait(afterResponse.drain);
    final limit = left() < .zero ? Duration.zero : left();
    final stopped = await Future.wait([
      ?jobs?.stop(timeout: limit),
      ?relay?.stop(timeout: limit),
    ]);
    if (stopped.contains(false)) finished = false;
    await server.close(force: true);
    await adminServer?.close(force: true);
    await closing.catchError((Object _) {});
    await adminClosing?.catchError((Object _) {});
    await sockets;
    return finished;
  }

  @override
  String toString() => 'ShelfServer($url)';
}

/// Builds the app with [build], writes its route listing to [out], and serves it on [host] and [port].
///
/// If [build] gives a `Fail` or throws, writes each issue to [err], and gives a `Fail` with the issues. Then the
/// port does not open. If the port does not open, the result is a `Fail` with `Unavailable`. The default [out] is
/// the standard output, and the default [err] is the standard error. This function does not throw.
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
/// work, the result is a `Fail`, and the port does not open. If [jobs] is `true` and the app has the built-in job
/// `cadence.outbox_relay`, that job delivers the entries, and the server does not run a second relay.
///
/// If you give [adminPort], the server also listens on that port on the same [host]. The admin port serves only the
/// paths that start with [adminPrefix], for example the routes of `adminRoutes`. The main port gives `404` for these
/// paths, also after a path version such as `/v1/_admin`. Thus a firewall can keep the admin port private. If the
/// admin port does not open, the result is a `Fail` with `Unavailable`.
///
/// The [timeouts] set the idle time of a kept-alive connection. The default is 60 seconds.
Future<Checked<ShelfServer>> startShelf<R, D>(
  Future<Checked<App<R, D>>> Function() build, {
  Object host = 'localhost',
  int port = 8080,
  ClientIp clientIp = const ClientIp.socket(),
  bool jobs = false,
  RelayOptions? relay,
  int? adminPort,
  String adminPrefix = '/_admin',
  ServerTimeouts timeouts = .standard,
  StringSink? out,
  StringSink? err,
}) async {
  final output = out ?? stdout;
  final errors = err ?? stderr;
  Checked<App<R, D>> built;
  try {
    built = await build();
  } on Object catch (error, stackTrace) {
    built = Fail(Issues.single(Unexpected(error, stackTrace)));
  }
  // Refuse an authenticator that trusts a gateway. shelf has no gateway that verifies the claims.
  if (built case Pass(value: final app)) {
    if (refuseGatewayTrustOf(app, runtime: 'shelf') case Fail(:final issues)) {
      built = Fail<App<R, D>>(issues);
    }
  }
  final App<R, D> app;
  switch (built) {
    case Fail(:final issues):
      errors.writeln('The app did not build. Issues: ${issues.length}.');
      for (final issue in issues) {
        errors.writeln(_line(issue));
      }
      return Fail(issues);
    case Pass(:final value):
      app = value;
  }
  final runJobs = jobs && app.jobRegistry.jobs.isNotEmpty;
  final relayJob = runJobs && app.jobRegistry.jobs.any((job) => job.name == RelayJobOptions.name);
  RelayWorker<R, D>? relayWorker;
  if (relay != null && !relayJob) {
    switch (OutboxRelay.of(
      app,
      batch: relay.batch,
      lease: relay.lease,
      eagerGrace: relay.eagerGrace,
      retry: relay.retry,
    )) {
      case Fail(:final issues):
        errors.writeln('The outbox relay did not start. Issues: ${issues.length}.');
        for (final issue in issues) {
          errors.writeln(_line(issue));
        }
        return Fail(issues);
      case Pass(:final value):
        relayWorker = RelayWorker<R, D>(
          value,
          idle: relay.idle,
          wake: relay.wake,
          onBatch: (result) => _writeBatch(result, output, errors),
        );
    }
  }
  output
    ..writeln(app.describe())
    ..writeln();
  final TrackedServerSocket connections;
  try {
    connections = TrackedServerSocket(await ServerSocket.bind(host, port));
  } on Object catch (error) {
    errors.writeln('The server did not open $host:$port: $error');
    return Fail(Issues.single(const Unavailable()));
  }
  // Listen on a tracked socket. Then the server can close the connection of a client that does not read.
  final server = HttpServer.listenOn(connections);
  timeouts.applyTo(server);
  TrackedServerSocket? adminConnections;
  if (adminPort != null) {
    try {
      adminConnections = TrackedServerSocket(await ServerSocket.bind(host, adminPort));
    } on Object catch (error) {
      await server.close(force: true);
      await connections.close();
      errors.writeln('The admin server did not open $host:$adminPort: $error');
      return Fail(Issues.single(const Unavailable()));
    }
  }
  final adminServer = adminConnections == null ? null : HttpServer.listenOn(adminConnections);
  if (adminServer != null) timeouts.applyTo(adminServer);
  final queue = AfterResponseQueue();
  final workers = runJobs
      ? JobWorkers<R, D>(
          JobRunner.of(app),
          onFail: (where, issues) {
            errors.writeln('A job $where failed. Issues: ${issues.length}.');
            for (final issue in issues) {
              errors.writeln(_line(issue));
            }
          },
        )
      : null;
  final handler = toShelf(app, afterResponse: queue, clientIp: clientIp);
  bool isAdmin(shelf.Request request) {
    // The engine removes a path version before it routes. Thus `/v1/_admin/info` is an admin path too.
    final path = app.versions.unversionedPath(request.requestedUri.path);
    return path == adminPrefix || path.startsWith('$adminPrefix/');
  }

  final running = ShelfServer._(
    server,
    queue,
    adminServer == null ? handler : (request) => isAdmin(request) ? shelf.Response.notFound(null) : handler(request),
    jobs: workers,
    relay: relayWorker,
    adminServer: adminServer,
    adminHandler: (request) => isAdmin(request) ? handler(request) : shelf.Response.notFound(null),
    onError: (error, stackTrace) => errors
      ..writeln('A request failed outside the engine: $error')
      ..writeln(stackTrace),
    connections: connections,
    adminConnections: adminConnections,
    unreadWait: app.unreadBodyWait,
  );
  output.writeln('Client IP: $clientIp');
  if (workers != null) {
    workers.start();
    output.writeln(
      'Jobs: ${[for (final MapEntry(:key, :value) in workers.queues.entries) '${key.name} ($value)'].join(', ')}',
    );
  }
  if (relayWorker != null) {
    relayWorker.start();
    output.writeln('Outbox relay: batch ${relayWorker.relay.batch}, idle ${relay!.idle.inMilliseconds} ms');
  } else if (relay != null) {
    output.writeln('Outbox relay: the job ${RelayJobOptions.name}');
  }
  if (running.adminUrl case final adminUrl?) output.writeln('Admin routes on ${adminUrl.resolve(adminPrefix)}');
  output.writeln('Listening on ${running.url}');
  return Pass(running);
}

/// Builds the app with [build], writes its route listing, and serves it on [host] and [port].
///
/// If the app does not build, writes each issue to the standard error, and stops the process with the exit code
/// 78 ([exitConfig]). The port does not open. If the port does not open, stops the process with the exit code 1.
///
/// On `SIGINT` or `SIGTERM`, stops the server with `ShelfServer.stop` and the [shutdownTimeout], then stops the
/// process with the exit code 0. Windows has no `SIGTERM`, so there only `SIGINT` (Ctrl+C) stops the server.
///
/// The [clientIp] strategy decides the address of each client. The default trusts no header. If [jobs] is `true`,
/// the server also runs the workers and the scheduler of the jobs of the app. If you give [relay], the server also
/// runs the outbox relay of the app with these options. If you give [adminPort], the paths that start with
/// [adminPrefix] are served only on that port. The [timeouts] set the idle time of a kept-alive connection. The default is 60 seconds. See `startShelf`.
Future<void> serveShelf<R, D>(
  Future<Checked<App<R, D>>> Function() build, {
  Object host = 'localhost',
  int port = 8080,
  ClientIp clientIp = const ClientIp.socket(),
  bool jobs = false,
  RelayOptions? relay,
  int? adminPort,
  String adminPrefix = '/_admin',
  ServerTimeouts timeouts = .standard,
  Duration shutdownTimeout = defaultShutdownTimeout,
}) async {
  final ShelfServer server;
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
  final signal = await _stopSignals().first;
  stdout.writeln(
    'Stopping on $signal: ${server.openRequests} open requests, ${server.afterResponse.pending} after-response works.',
  );
  if (!await server.stop(timeout: shutdownTimeout)) {
    stderr.writeln('The server stopped work that did not finish in $shutdownTimeout.');
  }
  stdout.writeln('Stopped.');
  exit(0);
}

/// The signals that stop the server. Windows has no `SIGTERM`.
Stream<ProcessSignal> _stopSignals() {
  final controller = StreamController<ProcessSignal>();
  final subscriptions = [
    for (final signal in [ProcessSignal.sigint, if (!Platform.isWindows) ProcessSignal.sigterm])
      signal.watch().listen(controller.add),
  ];
  controller.onCancel = () async {
    for (final subscription in subscriptions) {
      await subscription.cancel();
    }
  };
  return controller.stream;
}

/// Writes a line to [out] for a batch with entries. Writes the issues of a failed claim or delivery to [err].
void _writeBatch(Checked<RelayReport> result, StringSink out, StringSink err) {
  switch (result) {
    case Fail(:final issues):
      err.writeln('The outbox relay did not claim a batch. Issues: ${issues.length}.');
      for (final issue in issues) {
        err.writeln(_line(issue));
      }
    case Pass(value: final report) when report.claimed > 0:
      out.writeln('Outbox relay: $report');
      for (final MapEntry(key: id, value: issues) in report.failures.entries) {
        err.writeln('The outbox relay did not deliver $id. Issues: ${issues.length}.');
        for (final issue in issues) {
          err.writeln(_line(issue));
        }
      }
    case Pass():
      break;
  }
}

String _line(Issue issue) => '  - ${issue.describe()}';
