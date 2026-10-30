/// The time limits of the connections of a server.
library;

import 'dart:io';

/// The time limits of the connections of a server, as opposed to the `Timeouts` of a request.
///
/// ```dart
/// await serveShelf(build, timeouts: const ServerTimeouts(idle: Duration(seconds: 30)));
/// ```
final class ServerTimeouts {
  /// Makes the limits. The default [idle] time is 60 seconds.
  const ServerTimeouts({this.idle = standardIdle});

  /// The default idle time of a kept-alive connection: 60 seconds.
  static const standardIdle = Duration(seconds: 60);

  /// The default limits.
  static const standard = ServerTimeouts();

  /// The longest time that a kept-alive connection can wait for the next request, or `null` for no limit.
  ///
  /// The server checks the connections each [idle] time. Thus it closes a connection that waits after one to two
  /// times [idle]. A connection that waits for its first request has the same limit.
  final Duration? idle;

  /// Sets the limits on [server].
  void applyTo(HttpServer server) => server.idleTimeout = idle;

  @override
  bool operator ==(Object other) => other is ServerTimeouts && other.idle == idle;

  @override
  int get hashCode => idle.hashCode;

  @override
  String toString() => 'ServerTimeouts(idle: ${idle ?? 'none'})';
}
