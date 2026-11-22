/// The answer to a `dart:io` request with a shelf handler, with no change to the headers.
library;

import 'dart:io';

import 'package:cadence/cadence.dart' show reasonPhraseOf;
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
/// The response gets a `Date` header if it has none. If the length of the body is not known, the body goes in
/// chunks.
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
  HttpRequest request,
  shelf.Handler handler, {
  int unreadLimit = 1 << 20,
  Duration unreadWait = GuardedBody.defaultUnreadWait,
  void Function(Object error, StackTrace stackTrace)? onError,
  TrackedServerSocket? connections,
}) async {
  final headers = <String, List<String>>{};
  request.headers.forEach((name, values) => headers[name] = values);
  headers.remove(HttpHeaders.transferEncodingHeader);
  final body = GuardedBody(request);
  shelf.Response response;
  shelf.Request? incoming;
  // A forwarded header can change the path of `requestedUri`, or make it throw. The client sent it, so the response
  // is a 400.
  if (unsafeUriHeaderOf(headers) == null) {
    try {
      incoming = shelf.Request(
        request.method,
        request.requestedUri,
        protocolVersion: request.protocolVersion,
        headers: headers,
        body: body,
        context: {'shelf.io.connection_info': ?request.connectionInfo},
      );
    } on ArgumentError {
      // Shelf did not accept the target of the request. The client sent it, so the response is a 400.
    } on FormatException {
      // `dart:io` did not parse the URI of the request. The client sent it, so the response is a 400.
    }
  }
  if (incoming == null) {
    response = shelf.Response.badRequest();
  } else {
    try {
      response = await handler(incoming);
    } on Object catch (error, stackTrace) {
      _report(onError, error, stackTrace);
      response = shelf.Response.internalServerError();
    }
  }
  if (!await body.finish(
    limit: unreadLimit,
    wait: GuardedBody.waitAfter(response.statusCode, limit: unreadWait),
  )) {
    request.response.persistentConnection = false;
  }
  final info = request.connectionInfo;
  final guard = switch ((response.context[WriteGuard.contextKey], connections, info)) {
    (final Duration limit, final sockets?, final peer?) => WriteGuard(
      limit,
      () => sockets.destroy(peer.remoteAddress.address, peer.remotePort),
    ),
    _ => null,
  };
  await _write(response, request.response, guard);
}

/// Writes a `500` with no body to [out] in place of a response that `dart:io` did not accept. This does not throw.
Future<void> _writeError(HttpResponse out) async {
  try {
    out
      ..statusCode = HttpStatus.internalServerError
      ..persistentConnection = false;
    out.headers
      ..clear()
      ..contentLength = 0;
    await out.close();
  } on Object {
    // The connection is already closed.
  }
}

void _report(void Function(Object error, StackTrace stackTrace)? onError, Object error, StackTrace stackTrace) {
  try {
    onError?.call(error, stackTrace);
  } on Object {
    // The report failed. The response is still a 500.
  }
}

Future<void> _write(shelf.Response response, HttpResponse out, WriteGuard? guard) async {
  out.statusCode = response.statusCode;
  if (reasonPhraseOf(response.statusCode) case final phrase?) out.reasonPhrase = phrase;
  out
    ..headers.chunkedTransferEncoding = false
    ..headers.removeAll(HttpHeaders.contentTypeHeader);
  try {
    for (final MapEntry(key: name, value: values) in response.headersAll.entries) {
      if (values.length > 1) out.headers.noFolding(name);
      out.headers.set(name, values);
    }
  } on Object {
    // `dart:io` refuses a header with CR or LF. The engine refuses such a header first, so this is a safety net:
    // send a `500` with no body, and keep the server up.
    await _writeError(out);
    return;
  }
  final status = response.statusCode;
  if (response.contentLength == null && status >= 200 && status != 204 && status != 304) {
    out.headers.chunkedTransferEncoding = true;
  }
  if (!response.headers.containsKey(HttpHeaders.dateHeader)) out.headers.date = DateTime.now().toUtc();
  try {
    await out.addStream(guard == null ? response.read() : guard.stream(response.read()));
  } on Object {
    // The client closed the connection. Nothing can go to the client now.
  }
  try {
    // The last bytes can wait for the client after the stream ends.
    await (guard == null ? out.close() : out.close().timeout(guard.limit, onTimeout: guard.stall));
  } on Object {
    // The connection is already closed.
  }
}
