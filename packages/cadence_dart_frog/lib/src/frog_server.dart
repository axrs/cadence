/// The time limits of the connections of a dart_frog server: the idle time and the write time.
library;

import 'dart:async';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:dart_frog/dart_frog.dart';

/// Serves [handler] with the `serve` function of dart_frog on [ip] and [port], and applies the time limits of cadence.
///
/// The `serve` function makes its own `HttpServer`, so cadence cannot get its connections. Thus this function runs
/// `serve` with [FrogConnections]. The port of the server is then a `TrackedServerSocket`:
///
/// - The [timeouts] set the idle time of a kept-alive connection.
/// - `serveWith` gives each response the write time of the app. If a client does not read the response for longer
///   than this time, the server closes the connection.
///
/// The server sends no default headers of `dart:io`, for example `x-frame-options`. The `SecurityPolicy` of the app
/// gives the security headers.
///
/// `close` on the server also closes the port. If the port does not open, the result is a `Fail` with
/// `Unavailable`. This function does not throw.
Future<Checked<HttpServer>> serveFrog(
  Handler handler,
  InternetAddress ip,
  int port, {
  required ServerTimeouts timeouts,
}) async {
  try {
    final server = await IOOverrides.runWithIOOverrides(() => serve(handler, ip, port), FrogConnections());
    // The `SecurityPolicy` of the app gives the security headers, not `dart:io`.
    server.defaultResponseHeaders.clear();
    timeouts.applyTo(server);
    return Pass(server);
  } on Object catch (error) {
    return Fail(Issues.single(const Unavailable(), hint: Because('The port does not open ($error).')));
  }
}

/// The `IOOverrides` of [serveFrog]: each server socket that the zone opens is a `TrackedServerSocket`.
///
/// The requests of the server run in the zone too. Thus `serveWith` finds the connections of the server in
/// `IOOverrides.current`, and can close the connection of a client that does not read.
final class FrogConnections extends IOOverrides {
  final List<TrackedServerSocket> _sockets = [];

  /// Opens the server socket, and keeps its connections.
  @override
  Future<ServerSocket> serverSocketBind(
    Object? address,
    int port, {
    int backlog = 0,
    bool v6Only = false,
    bool shared = false,
  }) async {
    final socket = TrackedServerSocket(
      await super.serverSocketBind(address, port, backlog: backlog, v6Only: v6Only, shared: shared),
    );
    _sockets.add(socket);
    return socket;
  }

  /// Closes the connection with the client at [remoteAddress] and [remotePort] at once.
  ///
  /// Gives `false` if no server socket of the zone has this connection. This method does not throw.
  bool destroy(String remoteAddress, int remotePort) =>
      _sockets.any((socket) => socket.destroy(remoteAddress, remotePort));

  /// Gives the guard of a response with the write time [limit], for the request with the [context] of shelf.
  ///
  /// If [limit] is `null`, the zone has no [FrogConnections], or the [context] has no connection, gives `null`.
  /// This method does not throw.
  static WriteGuard? guardOf(Map<String, Object> context, Duration? limit) =>
      switch ((limit, IOOverrides.current, context['shelf.io.connection_info'])) {
        (final Duration limit, final FrogConnections connections, final HttpConnectionInfo peer) => .new(
          limit,
          () => connections.destroy(peer.remoteAddress.address, peer.remotePort),
        ),
        _ => null,
      };
}
