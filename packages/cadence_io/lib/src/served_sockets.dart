/// The WebSocket endpoints of an app on a `dart:io` server.
library;

import 'dart:async';
import 'dart:io';

import 'package:cadence/cadence.dart';

import 'client_ip.dart';
import 'limited_socket.dart';
import 'request_parts.dart';
import 'write_http_response.dart';

/// Serves the opens, the messages and the closes of the sockets of an app on a `dart:io` server.
///
/// The adapters of shelf and of the cadence server use it. For each request that asks for a WebSocket:
///
/// 1. Reserve a new `ConnectionId` in the `LocalSockets` of the app.
/// 2. Give the open request to the engine, with the id in `RequestMeta.connectionId`.
/// 3. If the response is `101`, upgrade the socket and attach it. Else write the response, and detach the id.
/// 4. Give each text frame to `SocketRunner.message`, one after the other, then the close to `SocketRunner.close`.
///
/// The limits of `RequestLimits.sockets` apply:
///
/// - A message larger than `messageBytes` gets a close with `1009`. The socket reads the head of each frame, so it
///   does not keep the bytes of such a message. The upgrade does not agree to compression.
/// - A client that sends more than `messagesPerSecond` messages gets a close with `1008`.
/// - A binary frame gets a close with `1003`.
/// - A socket with no message for the `idle` time gets a close with `1001`.
final class ServedSockets {
  ServedSockets._(this.app, this.sockets, {required this.clientIp, required this.source}) : runner = app.socketRunner;

  /// Gives the sockets of the [app], or `null` if the app has no `LocalSockets` sender.
  static ServedSockets? of(App<Object?, Object?> app, {ClientIp clientIp = const ClientIp.socket(), String? source}) =>
      switch (app.socketSender) {
        final LocalSockets sockets => ._(app, sockets, clientIp: clientIp, source: source ?? 'server'),
        _ => null,
      };

  /// The app of the socket endpoints.
  final App<Object?, Object?> app;

  /// The open sockets of this process.
  final LocalSockets sockets;

  /// Runs the messages and the closes.
  final SocketRunner<Object?, Object?> runner;

  /// Decides the address of each client.
  final ClientIp clientIp;

  /// The value of `RequestMeta.source` of an open request.
  final String source;

  /// The open sockets of `dart:io`. Each value completes after the close of the socket ran.
  final Map<WebSocket, Future<void>> _open = {};

  /// Whether the [request] asks for a WebSocket.
  bool accepts(HttpRequest request) => WebSocketTransformer.isUpgradeRequest(request);

  /// Serves the open of a socket on `dart:io`. The future completes after the upgrade, or after the refusal is
  /// written.
  ///
  /// The engine runs the work after the response on [afterResponse]. This method does not throw.
  Future<void> serve(HttpRequest request, {required AfterResponseQueue afterResponse}) async {
    final handled = await open((id) => _requestOf(request, id), afterResponse: afterResponse);
    final connection = handled?.socket;
    if (connection == null) return _write(request, handled?.response ?? const RawResponse(status: 500));
    final Socket raw;
    try {
      raw = await request.response.detachSocket(writeHeaders: false);
    } on Object {
      return closed(connection.id);
    }
    final (address, port) = (request.connectionInfo?.remoteAddress, request.connectionInfo?.remotePort);
    final key = request.headers.value('sec-websocket-key') ?? '';
    await upgrade(
      connection.id,
      (input: raw, output: raw, key: key, address: address ?? InternetAddress.anyIPv4, port: port ?? 0),
    );
  }

  /// Upgrades the [raw] connection of the accepted open [id], and serves its socket.
  ///
  /// The method writes the `101` response for the key of the client, with no compression. A message larger than
  /// `SocketLimits.messageBytes` closes the socket with `1009`. The future completes after the upgrade. This method
  /// does not throw.
  Future<void> upgrade(ConnectionId id, RawConnection raw) async {
    try {
      raw.output.add(handshakeOf(raw.key));
    } on Object {
      return closed(id);
    }
    late final WebSocket socket;
    final limited = LimitedSocket(
      raw,
      limit: app.security.limits.sockets.messageBytes,
      onTooLarge: () => unawaited(_quietly(() => socket.close(WebSocketStatus.messageTooBig))),
    );
    socket = WebSocket.fromUpgradedSocket(limited, serverSide: true, compression: .compressionOff)
      ..pingInterval = app.security.limits.sockets.ping;
    attach(id, send: socket.add, close: socket.close);
    _open[socket] = _pumped(id, socket);
  }

  /// Runs the messages and the close of the [socket]. Then the [socket] is not in [_open].
  Future<void> _pumped(ConnectionId id, WebSocket socket) async {
    await pump(id, socket, close: socket.close);
    // `remove` gives this future. Do not wait for it here.
    unawaited(_open.remove(socket));
  }

  /// Gives the open request with a new connection id to the engine, or `null` if the engine failed.
  ///
  /// The connection id is reserved in [sockets] before the engine runs. If the response is not `101`, the id is
  /// detached. The engine runs the work after the response on [afterResponse]. This method does not throw.
  Future<Handled?> open(
    RawRequest Function(ConnectionId id) requestOf, {
    required AfterResponseQueue afterResponse,
  }) async {
    final id = ConnectionId('conn_${newRequestId().substring(4)}');
    sockets.reserve(id);
    try {
      final handled = await app.handle(requestOf(id));
      if (handled.afterResponse case final work?) afterResponse.schedule(work);
      if (handled.socket == null) sockets.detach(id);
      return handled;
    } on Object {
      sockets.detach(id);
      return null;
    }
  }

  /// Attaches the upgraded socket of the connection [id]. [send] writes a text frame, and [close] closes the socket
  /// with a code.
  void attach(
    ConnectionId id, {
    required void Function(String text) send,
    required Future<void> Function([int? code]) close,
  }) => sockets.attach(id, send: send, close: () => close(WebSocketStatus.normalClosure));

  /// Gives each frame of [frames] to `SocketRunner.message`, one after the other, then runs the close.
  ///
  /// A text frame is a `String`. Another frame, or a client that sends too fast, closes the socket with [close]. The
  /// future completes after the close of the connection. This method does not throw.
  Future<void> pump(
    ConnectionId id,
    Stream<Object?> frames, {
    required Future<void> Function([int? code]) close,
  }) async {
    final limits = app.security.limits.sockets;
    final recent = <DateTime>[];
    try {
      await for (final frame in frames.timeout(limits.idle, onTimeout: (sink) => sink.close())) {
        if (_refused(frame, recent, limits) case final code?) return await _quietly(() => close(code));
        await runner.message(id, frame! as String);
      }
      await _quietly(() => close(WebSocketStatus.goingAway));
    } on Object {
      // The client closed the socket in a wrong way. The close below still runs.
    } finally {
      await closed(id);
    }
  }

  /// Detaches the connection [id], and runs its close.
  Future<void> closed(ConnectionId id) async {
    sockets.detach(id);
    await runner.close(id);
  }

  /// Closes each open socket of `dart:io` with `1001`. Does not wait for `SocketHandler.onClose`.
  Future<void> close() => Future.wait([
    for (final socket in [..._open.keys]) _quietly(() => socket.close(WebSocketStatus.goingAway)),
  ]);

  /// Closes each open socket as [close] does, and waits for the message that runs and for `SocketHandler.onClose`.
  ///
  /// The future completes when no socket is open. The wait has no time limit, so use `StopDeadline.wait`.
  Future<void> stop() async {
    while (_open.isNotEmpty) {
      final ends = [..._open.values];
      unawaited(close());
      await Future.wait(ends);
    }
  }

  RawRequest _requestOf(HttpRequest request, ConnectionId id) {
    final headers = headersOfHttpRequest(request);
    final view = ConnectionView(
      requestedUri: connectionUri(request.requestedUri, headers),
      headers: headers,
      socketAddress: request.connectionInfo?.remoteAddress.address,
    );
    return RawRequest(
      method: HttpMethod(request.method.toUpperCase()),
      uri: clientIp.uriOf(view),
      headers: Headers.of(headers),
      body: RequestBody.empty(),
      meta: RequestMeta(
        requestId: newRequestId(),
        source: source,
        clientIp: clientIp.addressOf(view),
        connectionId: id,
        raw: request,
      ),
    );
  }

  int? _refused(Object? frame, List<DateTime> recent, SocketLimits limits) {
    if (frame is! String) return WebSocketStatus.unsupportedData;
    final now = app.clock.now();
    recent
      ..removeWhere((at) => now.difference(at) >= const Duration(seconds: 1))
      ..add(now);
    return recent.length > limits.messagesPerSecond ? WebSocketStatus.policyViolation : null;
  }

  Future<void> _write(HttpRequest request, RawResponse response) => writeHttpResponse(
    request.response,
    status: response.status,
    headers: response.wireHeaders(),
    body: response.body.stream ?? Stream.value(response.body.bytes ?? const []),
    length: response.body.length,
  );

  @override
  String toString() => 'ServedSockets(${_open.length} open)';
}

Future<void> _quietly(Future<void> Function() close) async {
  try {
    await close();
  } on Object {
    // The socket is already closed.
  }
}
