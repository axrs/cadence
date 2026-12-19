/// The change of a `RawResponse` into a relic response, and the relic handler of an app.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:relic/relic.dart' as relic;

import 'from_relic.dart';

/// Makes a relic handler that sends each request to [app].
///
/// The handler sends the request on the path of `answerGuarded`, with [fromRelic], and changes the response with
/// [toRelicResponse]. The handler does not throw.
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
/// with `Connection: close`, and does not call the app. See `unsafeUriHeaderOf`.
///
/// Give [webSockets] to close the open sockets at the stop of your server, with `ServedSockets.stop`. If you do not give
/// it, the handler makes its own from the app.
///
/// If [connections] is the socket of the server, the body of the response has the `Handled.writeTimeout` of the
/// engine. If the client does not read the body for that time, the connection closes. Relic writes the end of the
/// response, so the last bytes have no time limit.
relic.Handler toRelic(
  App<Object?, Object?> app, {
  String mountPath = '',
  AfterResponseQueue? afterResponse,
  ClientIp clientIp = const ClientIp.socket(),
  TrackedServerSocket? connections,
  ServedSockets? webSockets,
}) {
  final queue = afterResponse ?? AfterResponseQueue();
  final sockets = webSockets ?? ServedSockets.of(app, clientIp: clientIp, source: relicSource);
  return (request) async {
    if (sockets != null && _asksSocket(request)) {
      return _openSocket(sockets, request, mountPath: mountPath, clientIp: clientIp, afterResponse: queue);
    }
    final (:response, :writeTimeout) = await answerGuarded(
      app,
      queue,
      headers: connectionViewOf(request).headers,
      body: request.read(),
      requestOf: (body) => fromRelic(request, mountPath: mountPath, clientIp: clientIp, body: body),
    );
    return toRelicResponse(response, guard: _guardOf(writeTimeout, connections, request.connectionInfo.remote));
  };
}

/// Whether the [request] asks for a WebSocket: it has the header `Upgrade: websocket` and a key.
bool _asksSocket(relic.Request request) {
  final headers = connectionViewOf(request).headers;
  final upgrade = (headers['upgrade'] ?? const []).any(
    (value) => value.split(',').any((token) => token.trim().toLowerCase() == 'websocket'),
  );
  return upgrade && (headers['sec-websocket-key'] ?? const []).isNotEmpty;
}

/// Gives the open of a socket to the engine. If the engine answers `101`, takes the connection from relic.
///
/// The engine checks the origin of the open. `ServedSockets.upgrade` writes the `101` response and serves the socket,
/// with the limit of the size of a message.
Future<relic.Result> _openSocket(
  ServedSockets sockets,
  relic.Request request, {
  required String mountPath,
  required ClientIp clientIp,
  required AfterResponseQueue afterResponse,
}) async {
  final handled = await sockets.open(
    (id) => fromRelic(request, mountPath: mountPath, clientIp: clientIp, body: const Stream.empty(), connectionId: id),
    afterResponse: afterResponse,
  );
  final connection = handled?.socket;
  if (connection == null) return toRelicResponse(handled?.response ?? const RawResponse(status: 500));
  final raw = _rawOf(request);
  return relic.Hijack((channel) => unawaited(sockets.upgrade(connection.id, raw(channel.stream, channel.sink))));
}

/// Gives the function that makes the raw connection of the socket of [request] from the stream and the sink of the
/// connection that relic gives.
RawConnection Function(Stream<Uint8List>, StreamSink<Uint8List>) _rawOf(relic.Request request) {
  final remote = request.connectionInfo.remote;
  final key = connectionViewOf(request).headers['sec-websocket-key']!.first;
  final address = InternetAddress.tryParse(addressText(remote.address)) ?? InternetAddress.anyIPv4;
  return (input, output) => (input: input, output: _bytesSink(output), key: key, address: address, port: remote.port);
}

/// Gives a sink of bytes that writes each list to [sink] as a `Uint8List`. The sink of relic takes only that type.
StreamSink<List<int>> _bytesSink(StreamSink<Uint8List> sink) {
  final bytes = StreamController<List<int>>();
  unawaited(
    sink
        .addStream(bytes.stream.map((list) => list is Uint8List ? list : Uint8List.fromList(list)))
        .then((_) => sink.close(), onError: (Object _) => sink.close()),
  );
  return bytes.sink;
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
    final mount = (path.startsWith('/') ? path : '/$path').replaceFirst(_trailingSlashes, '');
    final handler = toRelic(app, mountPath: mount, afterResponse: afterResponse, clientIp: clientIp);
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
/// - The `Content-Encoding` of the body. `RawResponse.wireHeaders` gives these headers.
/// - The bytes of the body, or its stream. If the length of a stream is known, relic sends a `Content-Length`.
///   Else relic sends the stream with chunked transfer encoding.
///
/// Relic writes the `Content-Type` and the `Content-Length` from the body, thus the headers of the result do not
/// have them. If the content type is not correct, the body has no type. This function does not read a stream body,
/// and it does not throw.
///
/// If [guard] is not `null`, the body goes as a stream with its time limit.
relic.Response toRelicResponse(RawResponse response, {WriteGuard? guard}) {
  final headers = response.wireHeaders()..remove('content-length');
  final type = _bodyType(headers.remove('content-type')?.firstOrNull);
  return relic.Response(
    response.status,
    headers: relic.Headers.fromMap(headers),
    body: _relicBody(response.body, type, guard: guard),
  );
}

/// Gives the relic body of the [body] with the [type]. If there is a [guard], the guard watches the write.
relic.Body _relicBody(EncodedBody body, relic.BodyType? type, {required WriteGuard? guard}) =>
    switch ((body.stream, body.bytes)) {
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
    };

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
      encoding: charset == null ? null : (Encoding.getByName(charset) ?? _Named(charset)),
      parameters: {
        for (final MapEntry(:key, :value) in header.parameters.entries)
          if (key.toLowerCase() != 'charset') key: value,
      },
    )..validate();
  } on Object {
    return null;
  }
}

/// The `/` characters at the end of a mount path.
final _trailingSlashes = RegExp(r'/+$');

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
