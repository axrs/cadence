/// The change of a shelf request into a `RawRequest`.
library;

import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:shelf/shelf.dart' as shelf;

import 'client_ip.dart';

/// The source of each request that this adapter makes.
const shelfSource = 'shelf';

final _random = Random.secure();

/// Changes the shelf [request] into a `RawRequest`.
///
/// The result has:
///
/// - The method, the path and the query of the request. The URI also has the host that shelf gives, and the scheme
///   that [clientIp] decides. Behind a trusted proxy that ends TLS, the scheme is `https`.
/// - Each value of each header. A repeated header keeps all its values, in their sequence. Thus the cookies of all
///   `Cookie` headers stay in the request.
/// - The body as a stream, with the length that the request declares. The core reads the body only to the limit
///   of the endpoint.
/// - The [pathParameters] that the runtime found. If [pathParameters] is empty, the route table finds them.
/// - A new request id of the form `req_` and 24 hexadecimal digits, and the source `shelf`.
/// - The address of the client that [clientIp] decides. The default trusts no header.
///
/// The original shelf request is in `meta.raw`. This function does not read the body, and it does not throw.
RawRequest fromShelf(
  shelf.Request request, {
  Map<String, String> pathParameters = const {},
  ClientIp clientIp = const ClientIp.socket(),
}) => RawRequest(
  method: HttpMethod(request.method.toUpperCase()),
  uri: clientIp.uriOf(request),
  headers: Headers.of(request.headersAll),
  body: RequestBody.stream(request.read(), contentLength: request.contentLength),
  pathParameters: pathParameters,
  meta: RequestMeta(
    requestId: _requestId(),
    source: shelfSource,
    clientIp: clientIp.resolve(request),
    raw: request,
  ),
);

/// Makes a request id from 12 random bytes.
String _requestId() =>
    'req_${[for (var i = 0; i < 12; i++) _random.nextInt(256).toRadixString(16).padLeft(2, '0')].join()}';
