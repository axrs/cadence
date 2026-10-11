/// The change of a relic request into a `RawRequest`.
library;

import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:relic/relic.dart' as relic;

/// The source of each request that this adapter makes.
const relicSource = 'relic';

final _random = Random.secure();

/// Changes the relic [request] into a `RawRequest`.
///
/// The result has:
///
/// - The method and the URL of the request.
/// - Each value of each header, with the lowercase name. A repeated header keeps all its values, in their sequence.
/// - The body as a stream, with the length that the request declares. The core reads the body only to the limit
///   of the endpoint.
/// - The [pathParameters] that the runtime found. If [pathParameters] is empty, the route table finds them.
/// - A new request id of the form `req_` and 24 hexadecimal digits, and the source `relic`.
/// - The address of the socket of the client, if relic knows it. This adapter trusts no header for the address.
/// - The [mountPath], if a `RelicApp` serves the app under a path. The routes of the app match the path without it.
///
/// The original relic request is in `meta.raw`. This function does not read the body, and it does not throw.
RawRequest fromRelic(
  relic.Request request, {
  Map<String, String> pathParameters = const {},
  String mountPath = '',
}) {
  final headers = request.headers;
  final remote = request.connectionInfo.remote;
  return RawRequest(
    method: HttpMethod(request.method.value),
    uri: request.url,
    headers: Headers.of({for (final name in headers.names) name.lower: headers.values(name).toList()}),
    body: RequestBody.stream(request.read(), contentLength: request.body.contentLength ?? headers.contentLength),
    pathParameters: pathParameters,
    meta: RequestMeta(
      requestId: _requestId(),
      source: relicSource,
      clientIp: remote.port == 0 ? null : '${remote.address}',
      raw: request,
      mountPath: mountPath,
    ),
  );
}

/// Makes a request id from 12 random bytes.
String _requestId() =>
    'req_${[for (var i = 0; i < 12; i++) _random.nextInt(256).toRadixString(16).padLeft(2, '0')].join()}';
