/// One worker: a `dart:io` server that serves an app in the current process.
library;

import 'dart:async';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_io/cadence_io.dart';

import 'from_http_request.dart';
import 'proxied_socket.dart';
import 'write_raw_response.dart';

/// Answers the `dart:io` [request] with [app], and writes the response.
///
/// The steps are:
///
/// 1. Send the request on the path of `answerGuarded`, with [fromHttpRequest]. The body is a `GuardedBody`. If
///    `App.handle` throws, the response is a `500` with no body.
/// 2. If more than [unreadLimit] bytes of the body remain after the app, close the connection after the response.
///    Thus the client sees a `413`, also if the engine stops to read a chunked body at the limit.
/// 3. Give the after-response work of the request to [afterResponse], if there is work.
/// 4. Write the response with [writeRawResponse]. If [connections] is the socket of the server, the write has the
///    `Handled.writeTimeout` of the engine. If the client does not read for that time, the connection closes.
///
/// The [clientIp] strategy decides `RequestMeta.clientIp` and the scheme of the URI. The default trusts no header.
/// If `Host`, `X-Forwarded-Host` or `X-Forwarded-Proto` can change the path of the request, the response is `400`.
/// Then the app does not get the request, and the response has `Connection: close`. See `unsafeUriHeaderOf`. This
/// function does not throw.
Future<void> handleHttpRequest(
  App<Object?, Object?> app,
  HttpRequest request, {
  required AfterResponseQueue afterResponse,
  ClientIp clientIp = const ClientIp.socket(),
  int unreadLimit = GuardedBody.defaultUnreadLimit,
  TrackedServerSocket? connections,
}) async {
  final (:response, :writeTimeout) = await answerGuarded(
    app,
    afterResponse,
    headers: headersOfHttpRequest(request),
    body: request,
    requestOf: (body) => fromHttpRequest(request, body: body, clientIp: clientIp),
    unreadLimit: unreadLimit,
  );
  final guard = switch ((writeTimeout, connections, request.connectionInfo)) {
    (final limit?, final sockets?, final peer?) => WriteGuard.forPeer(
      limit,
      sockets,
      address: peer.remoteAddress.address,
      port: peer.remotePort,
    ),
    _ => null,
  };
  await writeRawResponse(request.response, response, guard: guard);
}

/// A worker: one `dart:io` server that serves an app in the current process.
///
/// ```dart
/// final worker = (await ServerWorker.start(app, port: 8080)).valueOrNull!;
/// print('Listening on ${worker.uri}');
/// ```
///
/// The server sends no default header of `dart:io`. The `SecurityPolicy` of the app decides the security headers.
///
/// Use [stop] to stop the worker and let the open work finish. Use [close] to stop it at once.
final class ServerWorker implements RunningServer {
  ServerWorker._({
    required this.server,
    required this.app,
    required this.afterResponse,
    required this.clientIp,
    required this.unreadLimit,
    required TrackedServerSocket connections,
  }) : _connections = connections,
       webSockets = ServedSockets.of(app, clientIp: clientIp, source: serverSource),
       uri = serverUri(server.address, server.port) {
    server.listen((request) => _open.track(_serve(request)));
  }

  Future<void> _serve(HttpRequest request) {
    final sockets = webSockets;
    if (sockets != null && sockets.accepts(request)) return sockets.serve(request, afterResponse: afterResponse);
    return handleHttpRequest(
      app,
      request,
      afterResponse: afterResponse,
      clientIp: clientIp,
      unreadLimit: unreadLimit,
      connections: _connections,
    );
  }

  /// Opens a `dart:io` server on [host] and [port], and serves [app] on it.
  ///
  /// The worker binds the address that `bindAddress` gives for [host], for example `127.0.0.1` for `localhost`.
  ///
  /// A [port] of `0` takes a free port. Read it from [uri]. If [shared] is `true`, more isolates of this process can
  /// open the same port. The [clientIp] strategy decides the address of each client. The default trusts no header.
  /// See `handleHttpRequest` for [unreadLimit].
  ///
  /// If you give [proxySecret], the worker gets its connections from the supervisor of `serveCadence`. Each
  /// connection starts with a line that has the secret and the address of the client. See [ProxiedServerSocket].
  ///
  /// The [timeouts] set the idle time of a kept-alive connection. The default is 60 seconds.
  ///
  /// If the name does not resolve or the port does not open, gives a `Fail` with `Unavailable`. This method does not
  /// throw.
  static Future<Checked<ServerWorker>> start(
    App<Object?, Object?> app, {
    Object host = 'localhost',
    int port = defaultPort,
    bool shared = false,
    ClientIp clientIp = const ClientIp.socket(),
    int unreadLimit = GuardedBody.defaultUnreadLimit,
    String? proxySecret,
    ServerTimeouts timeouts = .standard,
  }) async {
    final TrackedServerSocket connections;
    switch (await bindServer(host, port, shared: shared)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: final socket):
        // Track each connection. Then the worker can close the connection of a client that does not read.
        connections = TrackedServerSocket(proxySecret == null ? socket : ProxiedServerSocket(socket, proxySecret));
    }
    final server = HttpServer.listenOn(connections)..defaultResponseHeaders.clear();
    timeouts.applyTo(server);
    return Pass(
      ServerWorker._(
        server: server,
        app: app,
        afterResponse: AfterResponseQueue(),
        clientIp: clientIp,
        unreadLimit: unreadLimit,
        connections: connections,
      ),
    );
  }

  /// The `dart:io` server.
  final HttpServer server;

  /// The app that the worker serves.
  final App<Object?, Object?> app;

  /// The queue of the after-response work of the requests.
  @override
  final AfterResponseQueue afterResponse;

  /// The strategy that decides the address of each client.
  final ClientIp clientIp;

  /// The most bytes of a body that the worker reads after the handler. See `handleHttpRequest`.
  final int unreadLimit;

  /// The WebSocket endpoints of the app, or `null` if the app has none. The worker closes them in [stop] and [close].
  final ServedSockets? webSockets;

  /// The address of the worker, for example `http://127.0.0.1:8080`. The host is the bound address. It stays the same after [close].
  final Uri uri;

  /// The port of the worker, for example `8080`. If the worker got port 0, this is the port that it opened.
  int get port => uri.port;

  final OpenRequests _open = OpenRequests();

  final TrackedServerSocket _connections;

  /// The number of requests that the worker did not answer yet.
  @override
  int get openRequests => _open.count;

  /// Stops the server at once, and closes each connection. The requests that are open do not finish.
  Future<void> close() async {
    await webSockets?.close();
    await server.close(force: true);
    await _closeSocket();
  }

  /// Closes the socket of the server. `HttpServer.close` does not close a socket that `HttpServer.listenOn` got.
  Future<void> _closeSocket() => TrackedServerSocket.closeAll([_connections]);

  /// Stops the server, and lets the work that started finish in [timeout] at most.
  ///
  /// The steps are:
  ///
  /// 1. Stop the new connections.
  /// 2. Wait for the requests that are open.
  /// 3. Wait for the after-response work, also the work of the requests in step 2.
  /// 4. Close all connections.
  ///
  /// Gives `true` if all work finished before the limit. Gives `false` if the worker stopped work that did not
  /// finish. This method does not throw.
  @override
  Future<bool> stop({Duration timeout = defaultShutdownTimeout}) async {
    final deadline = StopDeadline(timeout);
    final closing = server.close();
    final socket = _closeSocket();
    await webSockets?.close();
    // If the requests do not finish in the time, do not wait for the after-response work.
    final drained = await deadline.wait(_open.done) && await deadline.wait(afterResponse.drain);
    await server.close(force: true);
    await closing.catchError((Object _) {});
    await socket;
    return drained;
  }

  @override
  String toString() => 'ServerWorker($uri)';
}
