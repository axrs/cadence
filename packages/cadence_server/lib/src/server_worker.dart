/// One worker: a `dart:io` server that serves an app in the current process.
library;

import 'dart:async';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_io/cadence_io.dart';

import 'from_http_request.dart';
import 'write_raw_response.dart';

/// Answers the `dart:io` [request] with [app], and writes the response.
///
/// The steps are:
///
/// 1. Change the request with [fromHttpRequest]. The body is a `GuardedBody`.
/// 2. Call `App.handle`. If it throws, the response is a `500` with no body.
/// 3. Read the rest of the body of the request. If more than [unreadLimit] bytes remain, close the connection after
///    the response. Thus the client sees a `413`, also if the engine stops to read a chunked body at the limit.
/// 4. Give the after-response work of the request to [afterResponse], if there is work.
/// 5. Write the response with [writeRawResponse].
///
/// The [clientIp] strategy decides `RequestMeta.clientIp` and the scheme of the URI. The default trusts no header.
/// This function does not throw.
Future<void> answerHttpRequest(
  HttpRequest request,
  App<Object?, Object?> app, {
  required AfterResponseQueue afterResponse,
  ClientIp clientIp = const ClientIp.socket(),
  int unreadLimit = 1 << 20,
}) async {
  final body = GuardedBody(request);
  RawResponse response;
  Future<void> Function()? work;
  try {
    final handled = await app.handle(fromHttpRequest(request, body: body, clientIp: clientIp));
    response = handled.response;
    work = handled.afterResponse;
  } on Object {
    response = const RawResponse(status: 500);
  }
  if (!await body.finish(limit: unreadLimit)) request.response.persistentConnection = false;
  if (work != null) afterResponse.schedule(work);
  await writeRawResponse(response, request.response);
}

/// A worker: one `dart:io` server that serves an app in the current process.
///
/// ```dart
/// final worker = (await ServerWorker.start(app, port: 8080)).valueOrNull!;
/// print('Listening on ${worker.url}');
/// ```
///
/// The server sends no default header of `dart:io`. The `SecurityPolicy` of the app decides the security headers.
final class ServerWorker {
  ServerWorker._(this.server, this.app, this.afterResponse, this.clientIp, this.unreadLimit)
    : url = Uri(scheme: 'http', host: server.address.host, port: server.port) {
    server.listen((request) {
      late final Future<void> answer;
      answer = answerHttpRequest(
        request,
        app,
        afterResponse: afterResponse,
        clientIp: clientIp,
        unreadLimit: unreadLimit,
      ).whenComplete(() => _open.remove(answer));
      _open.add(answer);
    });
  }

  /// Opens a `dart:io` server on [host] and [port], and serves [app] on it.
  ///
  /// A [port] of `0` takes a free port. Read it from [url]. If [shared] is `true`, more isolates of this process can
  /// open the same port. The [clientIp] strategy decides the address of each client. The default trusts no header.
  /// See `answerHttpRequest` for [unreadLimit].
  ///
  /// If the port does not open, gives a `Fail` with `Unavailable`. This method does not throw.
  static Future<Checked<ServerWorker>> start(
    App<Object?, Object?> app, {
    Object host = 'localhost',
    int port = 8080,
    bool shared = false,
    ClientIp clientIp = const ClientIp.socket(),
    int unreadLimit = 1 << 20,
  }) async {
    final HttpServer server;
    try {
      server = await HttpServer.bind(host, port, shared: shared);
    } on Object catch (error) {
      return Fail(Issues.single(const Unavailable(), hint: Because('The server did not open $host:$port: $error')));
    }
    server.defaultResponseHeaders.clear();
    return Pass(ServerWorker._(server, app, AfterResponseQueue(), clientIp, unreadLimit));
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

  /// The address of the worker, for example `http://localhost:8080`. It stays the same after [close].
  final Uri url;

  final Set<Future<void>> _open = {};

  /// The number of requests that the worker did not answer yet.
  int get openRequests => _open.length;

  /// Stops the server at once, and closes each connection. The requests that are open do not finish.
  Future<void> close() => server.close(force: true);

  @override
  String toString() => 'ServerWorker($url)';
}
