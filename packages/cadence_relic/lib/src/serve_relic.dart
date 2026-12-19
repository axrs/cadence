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

part 'relic_server.dart';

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
}) {
  final options = ServerOptions(
    host: host,
    port: port,
    clientIp: clientIp,
    jobs: jobs,
    relay: relay,
    adminPort: adminPort,
    adminPrefix: adminPrefix,
    timeouts: timeouts,
    out: out,
    err: err,
  );
  return startServer(build, runtime: relicSource, options: options, serve: _RelicServe<R, D>(options).call);
}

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
}) => serveStarted(
  startRelic(
    build,
    host: host,
    port: port,
    clientIp: clientIp,
    jobs: jobs,
    relay: relay,
    adminPort: adminPort,
    adminPrefix: adminPrefix,
    timeouts: timeouts,
  ),
  shutdownTimeout: shutdownTimeout,
);

/// The relic adapter of a `dart:io` server on [socket], with the idle time of [timeouts].
relic.IOAdapter _adapterOf(ServerSocket socket, ServerTimeouts timeouts) =>
    relic.IOAdapter(HttpServer.listenOn(socket)..idleTimeout = timeouts.idle);

/// The serve step of a Relic server, with the options of its start.
final class _RelicServe<R, D> {
  const _RelicServe(this.options);

  /// The options of the start.
  final ServerOptions options;

  /// Gives `true` if the [path] is an admin route of the [app].
  bool _isAdmin(App<R, D> app, String path) => isAdminPath(app, options.adminPrefix, path);

  /// Serves the [app] on the sockets of the [parts], with the workers of the [parts].
  Future<CadenceRelicServer> call(App<R, D> app, ServerParts<R, D> parts) async {
    final (:connections, :adminConnections, :jobs, :relay) = parts;
    final relicApp = relic.RelicApp();
    // Listen on a tracked socket. Then the server can close the connection of a client that does not read.
    final server = await relicApp.run(() => _adapterOf(connections, options.timeouts));
    final adminApp = adminConnections == null ? null : relic.RelicApp();
    final adminServer = await _runAdmin(adminApp, adminConnections);
    final running = CadenceRelicServer._(
      relicApp,
      serverUri(connections.address, server.port),
      AfterResponseQueue(),
      adminApp: adminApp,
      adminUri: adminServer == null ? null : serverUri(connections.address, adminServer.port),
      jobs: jobs,
      relay: relay,
      webSockets: ServedSockets.of(app, clientIp: options.clientIp, source: relicSource),
      sockets: [connections, ?adminConnections],
    );
    return _routed(app, running, (connections, adminConnections));
  }

  /// Runs the [admin] app on its [socket], or gives `null` if there is no admin port.
  Future<relic.RelicServer?> _runAdmin(relic.RelicApp? admin, TrackedServerSocket? socket) async =>
      admin == null || socket == null ? null : await admin.run(() => _adapterOf(socket, options.timeouts));

  /// Gives the requests of the main port and of the admin port of the [running] server to the [app].
  CadenceRelicServer _routed(
    App<R, D> app,
    CadenceRelicServer running,
    (TrackedServerSocket, TrackedServerSocket?) sockets,
  ) {
    final (connections, adminConnections) = sockets;
    relic.Handler handlerOf(TrackedServerSocket? connections) => toRelic(
      app,
      afterResponse: running.afterResponse,
      clientIp: options.clientIp,
      connections: connections,
      webSockets: running.webSockets,
    );
    final (handler, adminHandler) = (handlerOf(connections), handlerOf(adminConnections));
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
