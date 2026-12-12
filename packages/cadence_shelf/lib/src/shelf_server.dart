part of 'serve_shelf.dart';

/// A running server of an app.
final class CadenceShelfServer implements ListeningServer {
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
    this.webSockets,
    // `_closeSockets` closes the sockets in `stop`.
    // ignore: dispose-class-fields
  }) : _sockets = [?connections, ?adminConnections],
       uri = _uriOf(server),
       adminUri = adminServer == null ? null : _uriOf(adminServer) {
    _listen(server, handler, connections, sockets: webSockets);
    if (adminServer case final admin?) _listen(admin, adminHandler!, adminConnections);
  }

  static Uri _uriOf(HttpServer server) => serverUri(server.address, server.port);

  void _listen(
    HttpServer server,
    shelf.Handler handler,
    TrackedServerSocket? connections, {
    ServedSockets? sockets,
  }) => server.listen(
    (request) => _open.track(
      sockets != null && sockets.accepts(request)
          ? sockets.serve(request, afterResponse: afterResponse)
          : handleHttpRequest(handler, request, unreadWait: unreadWait, onError: onError, connections: connections),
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

  /// The WebSocket endpoints of the app, or `null` if the app has none. The server closes them in [stop] and [close].
  final ServedSockets? webSockets;

  /// The `dart:io` server.
  final HttpServer server;

  /// The `dart:io` server of the admin routes, or `null` if the admin routes use the port of [server].
  final HttpServer? adminServer;

  /// The address of the admin server, for example `http://127.0.0.1:8081`, or `null` if there is no admin server.
  @override
  final Uri? adminUri;

  /// The queue of the after-response work of the requests.
  @override
  final AfterResponseQueue afterResponse;

  /// The workers and the scheduler of the jobs, or `null` if the server does not run the jobs.
  final JobWorkers<Object?, Object?>? jobs;

  /// The outbox relay, or `null` if the server does not run the relay.
  final RelayWorker<Object?, Object?>? relay;

  /// The address of the server, for example `http://127.0.0.1:8080`. The host is the bound address. It stays the same after [stop].
  @override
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
    await webSockets?.close();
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
    await webSockets?.close();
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
