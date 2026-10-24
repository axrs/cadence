/// The change of a `dart:io` request into a `RawRequest`.
library;

import 'dart:io';
import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_io/cadence_io.dart';

/// The source of each request that this server makes.
const serverSource = 'server';

final _random = Random.secure();

/// Makes the [ConnectionView] of the `dart:io` [request]: the requested URI, each header value, and the address of
/// the socket.
///
/// The URI has no part from a forwarded header ([connectionUri]). `dart:io` takes the scheme from
/// `X-Forwarded-Proto` and the host from `X-Forwarded-Host`, which a client can send. Give [secure] `true` if the
/// server ends TLS itself.
ConnectionView connectionViewOfHttpRequest(HttpRequest request, {bool secure = false}) {
  final headers = _headersOf(request);
  return ConnectionView(
    requestedUri: connectionUri(request.requestedUri, headers, secure: secure),
    headers: headers,
    socketAddress: request.connectionInfo?.remoteAddress.address,
  );
}

/// Changes the `dart:io` [request] into a `RawRequest`.
///
/// The result has:
///
/// - The method, the path and the query of the request. The URI also has the host of the request, and the scheme
///   that [clientIp] decides. Behind a trusted proxy that ends TLS, the scheme is `https`.
/// - Each value of each header, with the lowercase name. A repeated header keeps all its values, in their sequence.
///   The result has no `Transfer-Encoding`, because the body is already decoded.
/// - The [body] as a stream, with the length that the request declares. The default [body] is the [request]. Give a
///   `GuardedBody` to read the body to the end after the handler.
/// - A new request id of the form `req_` and 24 hexadecimal digits, and the source `server`.
/// - The address of the client that [clientIp] decides. The default trusts no header.
///
/// The original `dart:io` request is in `meta.raw`. This function does not read the body, and it does not throw.
RawRequest fromHttpRequest(
  HttpRequest request, {
  Stream<List<int>>? body,
  ClientIp clientIp = const ClientIp.socket(),
}) {
  final view = connectionViewOfHttpRequest(request);
  return RawRequest(
    method: HttpMethod(request.method.toUpperCase()),
    uri: clientIp.uriFrom(view),
    headers: Headers.of(view.headers),
    body: RequestBody.stream(body ?? request, contentLength: request.contentLength < 0 ? null : request.contentLength),
    meta: RequestMeta(
      requestId: _requestId(),
      source: serverSource,
      clientIp: clientIp.addressOf(view),
      raw: request,
    ),
  );
}

/// Gives each value of each header of [request], with the lowercase name, and with no `Transfer-Encoding`.
Map<String, List<String>> _headersOf(HttpRequest request) {
  final headers = <String, List<String>>{};
  request.headers.forEach((name, values) => headers[name.toLowerCase()] = values);
  headers.remove(HttpHeaders.transferEncodingHeader);
  return headers;
}

/// Makes a request id from 12 random bytes.
String _requestId() =>
    'req_${[for (var i = 0; i < 12; i++) _random.nextInt(256).toRadixString(16).padLeft(2, '0')].join()}';
