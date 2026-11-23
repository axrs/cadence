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

/// The old name of `defaultShutdownTimeout` of `cadence_io`.
@Deprecated('Use defaultShutdownTimeout')
const serverShutdownTimeout = defaultShutdownTimeout;

/// Answers the `dart:io` [request] with [app], and writes the response.
///
/// The steps are:
///
/// 1. Change the request with [fromHttpRequest]. The body is a `GuardedBody`.
/// 2. Call `App.handle`. If it throws, the response is a `500` with no body.
/// 3. Read the rest of the body of the request. If more than [unreadLimit] bytes remain, close the connection after
///    the response. Thus the client sees a `413`, also if the engine stops to read a chunked body at the limit.
/// 4. Give the after-response work of the request to [afterResponse], if there is work.
/// 5. Write the response with [writeRawResponse]. If [connections] is the socket of the server, the write has the
///    `Handled.writeTimeout` of the engine. If the client does not read for that time, the connection closes.
///
/// The [clientIp] strategy decides `RequestMeta.clientIp` and the scheme of the URI. The default trusts no header.
/// If `Host`, `X-Forwarded-Host` or `X-Forwarded-Proto` can change the path of the request, the response is `400`,
/// and the app does not get the request. See `unsafeUriHeaderOf`. This function does not throw.
Future<void> answerHttpRequest(
  HttpRequest request,
  App<Object?, Object?> app, {
  required AfterResponseQueue afterResponse,
  ClientIp clientIp = const ClientIp.socket(),
  int unreadLimit = 1 << 20,
  TrackedServerSocket? connections,
}) async {
  final body = GuardedBody(request);
  RawResponse response;
  Future<void> Function()? work;
  Duration? writeTimeout;
  final headers = <String, List<String>>{};
  request.headers.forEach((name, values) => headers[name.toLowerCase()] = values);
  if (unsafeUriHeaderOf(headers) != null) {
    // A forwarded header can change the path of `requestedUri`, or make it throw. The client sent it.
    response = const RawResponse(status: 400);
  } else {
    try {
      final handled = await app.handle(fromHttpRequest(request, body: body, clientIp: clientIp));
      response = handled.response;
      work = handled.afterResponse;
      writeTimeout = handled.writeTimeout;
    } on Object {
      response = const RawResponse(status: 500);
    }
  }
  if (!await body.finish(
    limit: unreadLimit,
    wait: GuardedBody.waitAfter(response.status, limit: app.unreadBodyWait),
  )) {
    request.response.persistentConnection = false;
  }
  if (work != null) afterResponse.schedule(work);
  final info = request.connectionInfo;
  final guard = switch ((writeTimeout, connections, info)) {
    (final limit?, final sockets?, final peer?) => WriteGuard(
      limit,
      () => sockets.destroy(peer.remoteAddress.address, peer.remotePort),
    ),
    _ => null,
  };
  await writeRawResponse(response, request.response, guard: guard);
}

/// A worker: one `dart:io` server that serves an app in the current process.
///
/// ```dart
/// final worker = (await ServerWorker.start(app, port: 8080)).valueOrNull!;
/// print('Listening on ${worker.url}');
/// ```
///
/// The server sends no default header of `dart:io`. The `SecurityPolicy` of the app decides the security headers.
///
/// Use [stop] to stop the worker and let the open work finish. Use [close] to stop it at once.
final class ServerWorker {
  ServerWorker._(this.server, this.app, this.afterResponse, this.clientIp, this.unreadLimit, this._connections)
    : url = serverUrl(server.address, server.port) {
    server.listen((request) {
      // The closure reads the variable, so it must be `late`.
      // ignore: avoid-unnecessary-local-late
      late final Future<void> answer;
      answer = answerHttpRequest(
        request,
        app,
        afterResponse: afterResponse,
        clientIp: clientIp,
        unreadLimit: unreadLimit,
        connections: _connections,
      ).whenComplete(() => _open.remove(answer));
      _open.add(answer);
    });
  }

  /// Opens a `dart:io` server on [host] and [port], and serves [app] on it.
  ///
  /// The worker binds the address that `bindAddress` gives for [host], for example `127.0.0.1` for `localhost`.
  ///
  /// A [port] of `0` takes a free port. Read it from [url]. If [shared] is `true`, more isolates of this process can
  /// open the same port. The [clientIp] strategy decides the address of each client. The default trusts no header.
  /// See `answerHttpRequest` for [unreadLimit].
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
    int port = 8080,
    bool shared = false,
    ClientIp clientIp = const ClientIp.socket(),
    int unreadLimit = 1 << 20,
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
    return Pass(ServerWorker._(server, app, AfterResponseQueue(), clientIp, unreadLimit, connections));
  }

  /// The `dart:io` server.
  final HttpServer server;

  /// The app that the worker serves.
  final App<Object?, Object?> app;

  /// The queue of the after-response work of the requests.
  final AfterResponseQueue afterResponse;

  /// The strategy that decides the address of each client.
  final ClientIp clientIp;

  /// The most bytes of a body that the worker reads after the handler. See `answerHttpRequest`.
  final int unreadLimit;

  /// The address of the worker, for example `http://127.0.0.1:8080`. The host is the bound address. It stays the same after [close].
  final Uri url;

  /// The port of the worker, for example `8080`. If the worker got port 0, this is the port that it opened.
  int get port => url.port;

  final Set<Future<void>> _open = {};

  final TrackedServerSocket _connections;

  /// The number of requests that the worker did not answer yet.
  int get openRequests => _open.length;

  /// Stops the server at once, and closes each connection. The requests that are open do not finish.
  Future<void> close() async {
    await server.close(force: true);
    await _closeSocket();
  }

  /// Closes the socket of the server. `HttpServer.close` does not close a socket that `HttpServer.listenOn` got.
  Future<void> _closeSocket() async {
    try {
      await _connections.close();
    } on Object {
      // The socket is already closed.
    }
  }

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
  Future<bool> stop({Duration timeout = defaultShutdownTimeout}) async {
    final watch = Stopwatch()..start();
    Duration left() => timeout - watch.elapsed < .zero ? .zero : timeout - watch.elapsed;
    var finished = true;
    Future<void> wait(Future<void> Function() step) async {
      if (!finished) return;
      try {
        await step().timeout(left());
      } on Object {
        finished = false;
      }
    }

    final closing = server.close();
    final socket = _closeSocket();
    await wait(() async {
      while (_open.isNotEmpty) {
        await Future.wait([..._open]);
      }
    });
    await wait(afterResponse.drain);
    await server.close(force: true);
    await closing.catchError((Object _) {});
    await socket;
    return finished;
  }

  @override
  String toString() => 'ServerWorker($url)';
}
