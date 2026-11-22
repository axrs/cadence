/// The change of a relic request into a `RawRequest`.
library;

import 'dart:io';
import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:relic/relic.dart' as relic;

/// The source of each request that this adapter makes.
const relicSource = 'relic';

final _random = Random.secure();

/// Makes the [ConnectionView] of the relic [request]: the URL, each header value, and the address of the socket.
///
/// The URL has no part from a forwarded header ([connectionUri]). relic takes the URL from `dart:io`. `dart:io` takes
/// the scheme from `X-Forwarded-Proto` and the host from `X-Forwarded-Host`. A client can send these headers. Give
/// [secure] `true` if the server ends TLS itself.
ConnectionView connectionViewOf(relic.Request request, {bool secure = false}) {
  final names = request.headers;
  final remote = request.connectionInfo.remote;
  final headers = {for (final name in names.names) name.lower: names.values(name).toList()};
  return ConnectionView(
    requestedUri: connectionUri(request.url, headers, secure: secure),
    headers: headers,
    socketAddress: remote.port == 0 ? null : addressText(remote.address),
  );
}

/// Gives the text of the relic [address] in the form of `dart:io`.
///
/// relic writes an IPv4 address mapped to IPv6 as `::ffff:102:304`. `dart:io` writes `::ffff:1.2.3.4`. The tracked
/// sockets and the client address use the form of `dart:io`, so that the two agree on a dual-stack listener.
String addressText(relic.IPAddress address) => InternetAddress.fromRawAddress(address.bytes).address;

/// Changes the relic [request] into a `RawRequest`.
///
/// The result has:
///
/// - The method and the URL of the request. The URL has the scheme that [clientIp] decides. Behind a trusted proxy
///   that ends TLS, the scheme is `https`.
/// - Each value of each header, with the lowercase name. A repeated header keeps all its values, in their sequence.
/// - The body as a stream, with the length that the request declares. The core reads the body only to the limit
///   of the endpoint.
/// - The [pathParameters] that the runtime found. If [pathParameters] is empty, the route table finds them.
/// - A new request id of the form `req_` and 24 hexadecimal digits, and the source `relic`.
/// - The address of the client that [clientIp] decides. The default trusts no header.
/// - The [mountPath], if a `RelicApp` serves the app under a path. The routes of the app match the path without it.
///
/// If you give a [body], the result reads its bytes, and not the bytes of [request]. For example, give a
/// `GuardedBody` of the request. Then the rest of the body is discarded after the engine stops at the limit.
///
/// The original relic request is in `meta.raw`. This function does not read the body, and it does not throw.
RawRequest fromRelic(
  relic.Request request, {
  Map<String, String> pathParameters = const {},
  String mountPath = '',
  ClientIp clientIp = const ClientIp.socket(),
  Stream<List<int>>? body,
}) {
  final view = connectionViewOf(request);
  return RawRequest(
    method: HttpMethod(request.method.value),
    uri: clientIp.uriFrom(view),
    headers: Headers.of(view.headers),
    body: RequestBody.stream(
      body ?? request.read(),
      contentLength: request.body.contentLength ?? request.headers.contentLength,
    ),
    pathParameters: pathParameters,
    meta: RequestMeta(
      requestId: _requestId(),
      source: relicSource,
      clientIp: clientIp.addressOf(view),
      raw: request,
      mountPath: mountPath,
    ),
  );
}

/// Makes a request id from 12 random bytes.
String _requestId() =>
    'req_${[for (var i = 0; i < 12; i++) _random.nextInt(256).toRadixString(16).padLeft(2, '0')].join()}';
