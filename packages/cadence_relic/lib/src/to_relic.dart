/// The change of a `RawResponse` into a relic response, and the relic handler of an app.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:relic/relic.dart' as relic;

import 'from_relic.dart';

/// Makes a relic handler that sends each request to [app].
///
/// The handler changes the relic request with [fromRelic], calls `App.handle`, and changes the response with
/// [toRelicResponse]. The app does not throw, thus the handler does not throw.
///
/// The handler reads the body of the request to the end before it gives the response. If the engine stops at the
/// limit of the body and gives a `413`, the handler discards the rest. Else the server closes the connection, and
/// a client that uses the connection again does not see the response.
///
/// If the request has after-response work, for example `afterCommit` effects, the handler gives it to
/// [afterResponse]. The work starts after the handler returned the relic response, and does not delay it. Give your
/// own queue to wait for the work when the server stops. The default is a new queue for this handler.
///
/// The [mountPath] is the path under which a `RelicApp` serves the app, or the empty text. Use
/// `RelicApp.mountCadence` to give it.
///
/// The [clientIp] strategy decides `RequestMeta.clientIp` and the scheme of the URI. The default trusts no header.
///
/// If `Host`, `X-Forwarded-Host` or `X-Forwarded-Proto` can change the path of the request, the handler gives `400`
/// and does not call the app. See `unsafeUriHeaderOf`.
///
/// If [connections] is the socket of the server, the body of the response has the `Handled.writeTimeout` of the
/// engine. If the client does not read the body for that time, the connection closes. Relic writes the end of the
/// response, so the last bytes have no time limit.
relic.Handler cadenceHandler(
  App<Object?, Object?> app, {
  String mountPath = '',
  AfterResponseQueue? afterResponse,
  ClientIp clientIp = const ClientIp.socket(),
  TrackedServerSocket? connections,
}) {
  final queue = afterResponse ?? AfterResponseQueue();
  return (request) async {
    if (unsafeUriHeaderOf(connectionViewOf(request).headers) != null) {
      return toRelicResponse(const RawResponse(status: 400).closing());
    }
    final body = GuardedBody(request.read());
    final handled = await app.handle(fromRelic(request, mountPath: mountPath, clientIp: clientIp, body: body));
    final whole = await body.finish(wait: GuardedBody.waitAfter(handled.response.status, limit: app.unreadBodyWait));
    if (handled.afterResponse case final work?) queue.schedule(work);
    final guard = _guardOf(handled.writeTimeout, connections, request.connectionInfo.remote);
    return toRelicResponse(whole ? handled.response : handled.response.closing(), guard: guard);
  };
}

/// Gives the guard that closes the connection of the client at [remote] on [connections].
///
/// If [limit] or [connections] is `null`, gives `null`.
WriteGuard? _guardOf(Duration? limit, TrackedServerSocket? connections, relic.SocketAddress remote) => switch ((
  limit,
  connections,
)) {
  (final limit?, final sockets?) => .forPeer(limit, sockets, address: addressText(remote.address), port: remote.port),
  _ => null,
};

/// The mount of a cadence app in a `RelicApp`.
extension CadenceRelicApp on relic.RelicApp {
  /// Serves [app] for each method and each path under [path], beside the other routes of this `RelicApp`.
  ///
  /// ```dart
  /// final server = await (RelicApp()
  ///       ..mountCadence('/api', app)
  ///       ..get('/', serveIndexPage))
  ///     .serve(port: 8080);
  /// ```
  ///
  /// The routes of [app] match the path without [path]. Thus `GET /api/products/p1` gets to the route
  /// `/products/:id`. The app gives its own `404` and `405` for each path under [path]. The logs of the app show the
  /// full path. A [path] of `/` or the empty text serves the app for each path.
  ///
  /// Give an [afterResponse] queue to wait for the after-response work of the app when the server stops. The
  /// [clientIp] strategy decides the address of the client. The default trusts no header.
  void mountCadence(
    String path,
    App<Object?, Object?> app, {
    AfterResponseQueue? afterResponse,
    ClientIp clientIp = const ClientIp.socket(),
  }) {
    var mount = path.startsWith('/') ? path : '/$path';
    while (mount.endsWith('/')) {
      mount = mount.substring(0, mount.length - 1);
    }
    final handler = cadenceHandler(app, mountPath: mount, afterResponse: afterResponse, clientIp: clientIp);
    any(mount.isEmpty ? '/' : mount, handler);
    any('$mount/**', handler);
  }
}

/// Changes [response] into a relic response.
///
/// The result has:
///
/// - The status of [response].
/// - Each value of each header, grouped by the lowercase name. A repeated header, for example `Set-Cookie`, keeps
///   all its values, in their sequence.
/// - The `Content-Type` of the body, as the type of the relic body. If the headers also have a `Content-Type`, the
///   body decides the value with `EncodedBody.contentTypeFor`.
/// - The `Content-Encoding` of the body.
/// - The bytes of the body, or its stream. If the length of a stream is known, relic sends a `Content-Length`.
///   Else relic sends the stream with chunked transfer encoding.
///
/// Relic writes the `Content-Type` and the `Content-Length` from the body, thus the headers of the result do not
/// have them. If the content type is not correct, the body has no type. This function does not read a stream body,
/// and it does not throw.
///
/// If [guard] is not `null`, the body goes as a stream with its time limit.
relic.Response toRelicResponse(RawResponse response, {WriteGuard? guard}) {
  final headers = <String, List<String>>{};
  for (final MapEntry(:key, :value) in response.headers.entries) {
    (headers[key.toLowerCase()] ??= []).add(value);
  }
  headers.remove('content-length');
  final body = response.body;
  final type = _bodyType(body.contentTypeFor(headers.remove('content-type')?.join(', ')));
  if (body.contentEncoding case final encoding?) headers['content-encoding'] = [encoding];
  return relic.Response(
    response.status,
    headers: relic.Headers.fromMap(headers),
    body: switch ((body.stream, body.bytes)) {
      (final stream?, _) => relic.Body(
        stream: (guard == null ? stream : guard.stream(stream)).map(_uint8),
        contentLength: body.length,
        bodyType: type,
      ),
      (_, final bytes?) when guard != null => relic.Body(
        stream: guard.stream(Stream.value(bytes)).map(_uint8),
        contentLength: bytes.length,
        bodyType: type,
      ),
      (_, final bytes?) => relic.Body(bytes: _uint8(bytes), bodyType: type),
      _ => relic.Body.empty(),
    },
  );
}

/// Gives the [bytes] as a `Uint8List`. If they are one, does not copy them.
Uint8List _uint8(List<int> bytes) => bytes is Uint8List ? bytes : .fromList(bytes);

/// Gives the relic type of the [contentType], or `null` if there is no type or the type is not correct.
relic.BodyType? _bodyType(String? contentType) {
  if (contentType == null) return null;
  try {
    final header = relic.ContentTypeHeader.parse(contentType);
    // Do not use `BodyType.fromContentType`. It adds `charset=utf-8` to a text type that has no charset.
    // If `dart:convert` does not know the charset, for example `windows-1252`, keep its name with `_Named`.
    final charset = header.charset;
    return relic.BodyType(
      mimeType: header.mimeType,
      encoding: charset == null ? null : Encoding.getByName(charset) ?? _Named(charset),
      parameters: {
        for (final MapEntry(:key, :value) in header.parameters.entries)
          if (key.toLowerCase() != 'charset') key: value,
      },
    )..validate();
  } on Object {
    return null;
  }
}

/// A charset that `dart:convert` does not know. It keeps the name of the charset in the `Content-Type` header.
///
/// The body of a response is bytes, and relic does not convert them. The codec is Latin-1. Its decoder accepts each
/// byte.
final class _Named extends Encoding {
  _Named(this.name);

  @override
  final String name;

  @override
  Converter<String, List<int>> get encoder => const Latin1Encoder();

  @override
  Converter<List<int>, String> get decoder => const Latin1Decoder(allowInvalid: true);
}
