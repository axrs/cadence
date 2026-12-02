/// The answer to a `dart:io` request with a shelf handler, with no change to the headers.
library;

import 'dart:io';

import 'package:cadence_io/cadence_io.dart';
import 'package:shelf/shelf.dart' as shelf;

/// Answers the `dart:io` [request] with [handler], and writes the response.
///
/// Use it in place of `shelf_io.handleRequest`. The differences are:
///
/// - Each value of a repeated response header goes on its own line. `dart:io` does not join the values with a
///   comma.
/// - A response with no `Content-Type` has no `Content-Type`. `dart:io` does not add `text/plain`.
/// - The response has no `X-Powered-By` header.
///
/// As with `shelf_io`, the context of the shelf request has the connection at `shelf.io.connection_info`.
/// `ClientIp` reads the address of the peer from it.
///
/// The function reads the rest of the body of the request before it writes the response. If the handler does not
/// read the body, or cancels its subscription before the end, the function discards the rest. For example, the
/// engine stops at the limit of the body and gives a `413`. After a cancel, `dart:io` closes the connection, and the
/// client does not see the response. If the rest is larger than [unreadLimit] bytes, the function stops and closes
/// the connection. Then the client possibly does not see the response. If the rest does not come in [unreadWait],
/// the function sends the response and closes the connection.
///
/// The function writes the response with `writeHttpResponse`. The response gets a `Date` header if it has none. If
/// the length of the body is not known, the body goes in chunks. As with `shelf_io`, if the context of the response
/// has `false` at `shelf.io.buffer_output`, the function sends each chunk when the body gives it.
///
/// The context of the response can have a `Duration` at `WriteGuard.contextKey`, and [connections] can be the
/// socket of the server. Then the function closes the connection when one write waits longer than that time for the
/// client. Without
/// [connections], the response has no write timeout.
///
/// Some requests do not get to [handler]:
///
/// - If shelf does not accept the target of the request, the response is a `400` with the text `Bad Request`. For example, shelf
///   does not accept a query with an escape that is not UTF-8, such as `?q=%FF`.
/// - If `Host`, `X-Forwarded-Host` or `X-Forwarded-Proto` can change the path of the request, the response is also a
///   `400` with the text `Bad Request`. See `unsafeUriHeaderOf`.
/// - If [handler] throws, the function gives the error and its stack trace to [onError]. Then the response is a
///   `500` with the text `Internal Server Error`. The engine catches its own errors. Thus this error comes from code outside the engine, for
///   example a shelf middleware.
///
/// This function does not throw for an error of the handler, or for an error of [onError].
Future<void> handleHttpRequest(
  shelf.Handler handler,
  HttpRequest request, {
  int unreadLimit = GuardedBody.defaultUnreadLimit,
  Duration unreadWait = GuardedBody.defaultUnreadWait,
  void Function(Object error, StackTrace stackTrace)? onError,
  TrackedServerSocket? connections,
}) async {
  final body = GuardedBody(request);
  final incoming = _shelfRequest(request, body);
  final response = incoming == null ? shelf.Response.badRequest() : await _answer(handler, incoming, onError: onError);
  if (!await body.finish(
    limit: unreadLimit,
    wait: GuardedBody.waitAfter(response.statusCode, limit: unreadWait),
  )) {
    request.response.persistentConnection = false;
  }
  await _write(request.response, _guardOf(request, response, connections), response);
}

/// Gives the shelf request of the [request] with the [body], or `null` if the client sent a target that is not correct.
///
/// A forwarded header can change the path of `requestedUri`, or make it throw. The client sent it, so the response is
/// a 400.
shelf.Request? _shelfRequest(HttpRequest request, GuardedBody body) {
  final headers = headersOfHttpRequest(request);
  if (unsafeUriHeaderOf(headers) != null) return null;
  try {
    return shelf.Request(
      request.method,
      request.requestedUri,
      protocolVersion: request.protocolVersion,
      headers: headers,
      body: body,
      context: {'shelf.io.connection_info': ?request.connectionInfo},
    );
  } on ArgumentError {
    // Shelf did not accept the target of the request. The client sent it, so the response is a 400.
    return null;
  } on FormatException {
    // `dart:io` did not parse the URI of the request. The client sent it, so the response is a 400.
    return null;
  }
}

/// Gives the response of the [handler] to the [incoming] request.
///
/// If the handler throws, reports the error to [onError], and gives a 500.
Future<shelf.Response> _answer(
  shelf.Handler handler,
  shelf.Request incoming, {
  required void Function(Object error, StackTrace stackTrace)? onError,
}) async {
  try {
    return await handler(incoming);
  } on Object catch (error, stackTrace) {
    _report(onError, error, stackTrace);
    return shelf.Response.internalServerError();
  }
}

/// Gives the write guard of the [response] to the peer of the [request], or `null` if the response has no limit.
WriteGuard? _guardOf(HttpRequest request, shelf.Response response, TrackedServerSocket? connections) =>
    switch ((response.context[WriteGuard.contextKey], connections, request.connectionInfo)) {
      (final Duration limit, final sockets?, final peer?) => WriteGuard.forPeer(
        limit,
        sockets,
        address: peer.remoteAddress.address,
        port: peer.remotePort,
      ),
      _ => null,
    };

void _report(void Function(Object error, StackTrace stackTrace)? onError, Object error, StackTrace stackTrace) {
  try {
    onError?.call(error, stackTrace);
  } on Object {
    // The report failed. The response is still a 500.
  }
}

Future<void> _write(HttpResponse out, WriteGuard? guard, shelf.Response response) => writeHttpResponse(
  out,
  status: response.statusCode,
  headers: response.headersAll,
  body: response.read(),
  length: response.contentLength,
  buffer: response.context['shelf.io.buffer_output'] != false,
  guard: guard,
);
