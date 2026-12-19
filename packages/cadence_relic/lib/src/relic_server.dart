part of 'serve_relic.dart';

/// A cadence app that relic serves. [startRelic] makes it.
final class CadenceRelicServer implements ListeningServer {
  CadenceRelicServer._(
    this._relicApp,
    this.uri,
    this.afterResponse, {
    relic.RelicApp? adminApp,
    this.adminUri,
    this.jobs,
    this.relay,
    this.webSockets,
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
  @override
  final Uri uri;

  /// The port of the server, for example `8080`. If the server got port 0, this is the port that it opened.
  int get port => uri.port;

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

  /// The WebSocket endpoints of the app, or `null` if the app has none. The server closes them in [stop] and [close].
  final ServedSockets? webSockets;

  /// The number of requests that started and did not get their response.
  @override
  int get openRequests => _open.count;

  /// Stops the server, the [jobs] and the [relay] at once. Open requests and after-response work do not finish.
  ///
  /// An outbox entry that the relay did not deliver keeps its lease. A relay claims it again after the lease.
  Future<void> close() async {
    await webSockets?.close();
    await jobs?.stop(timeout: .zero);
    await relay?.stop(timeout: .zero);
    await _relicApp.close(force: true);
    await _adminApp?.close(force: true);
    await _closeSockets();
  }

  /// Stops the server, and lets the open work finish:
  ///
  /// 1. The server stops to accept connections.
  /// 2. The WebSockets close with `1001`, and `SocketHandler.onClose` of each one finishes.
  /// 3. The open requests get their responses.
  /// 4. The after-response work of the requests finishes.
  /// 5. The [jobs] and the [relay] stop, and the attempts and the batch that started finish.
  ///
  /// The steps share the [timeout]. If the work does not finish in the time, the server stops it and the result is
  /// `false`. Else the result is `true`. This method does not throw.
  @override
  Future<bool> stop({Duration timeout = defaultShutdownTimeout}) async {
    final deadline = StopDeadline(timeout);
    await _closeSockets();
    // Relic destroys the connection of each WebSocket when it closes. So the WebSockets must end first.
    await deadline.wait(() async => webSockets?.stop());
    final closed = await _closeWithGrace(deadline.left);
    final drained = await deadline.finishWork(open: _open, afterResponse: afterResponse, sockets: webSockets);
    final stopped = await deadline.stopWorkers(jobs: jobs, relay: relay);
    return closed && drained && stopped;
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
