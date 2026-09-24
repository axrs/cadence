/// The answer to a `dart:io` request with a shelf handler, with no change to the headers.
library;

import 'dart:io';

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
/// The response gets a `Date` header if it has none. If the length of the body is not known, the body goes in
/// chunks. If [handler] throws, the response is a `500` with no body. This function does not throw for an error of
/// the handler.
Future<void> handleHttpRequest(HttpRequest request, shelf.Handler handler) async {
  final headers = <String, List<String>>{};
  request.headers.forEach((name, values) => headers[name] = values);
  headers.remove(HttpHeaders.transferEncodingHeader);
  shelf.Response response;
  try {
    response = await handler(
      shelf.Request(
        request.method,
        request.requestedUri,
        protocolVersion: request.protocolVersion,
        headers: headers,
        body: request,
        context: {'shelf.io.connection_info': ?request.connectionInfo},
      ),
    );
  } on Object {
    response = shelf.Response.internalServerError();
  }
  await _write(response, request.response);
}

Future<void> _write(shelf.Response response, HttpResponse out) async {
  out
    ..statusCode = response.statusCode
    ..headers.chunkedTransferEncoding = false
    ..headers.removeAll(HttpHeaders.contentTypeHeader);
  for (final MapEntry(key: name, value: values) in response.headersAll.entries) {
    if (values.length > 1) out.headers.noFolding(name);
    out.headers.set(name, values);
  }
  final status = response.statusCode;
  if (response.contentLength == null && status >= 200 && status != 204 && status != 304) {
    out.headers.chunkedTransferEncoding = true;
  }
  if (!response.headers.containsKey(HttpHeaders.dateHeader)) out.headers.date = DateTime.now().toUtc();
  try {
    await out.addStream(response.read());
  } on Object {
    // The client closed the connection. Nothing can go to the client now.
  }
  await out.close();
}
