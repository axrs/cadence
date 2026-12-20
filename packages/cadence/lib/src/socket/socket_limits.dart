/// The limits of the WebSocket connections.
library;

/// The limits of the WebSocket connections, in `RequestLimits.sockets`.
///
/// The `SocketRunner` checks [messageBytes]. The adapter of a server also checks [messageBytes] in the frames, and
/// checks [messagesPerSecond] and [idle]. It sends a ping each [ping] time. The engine checks [connections] at the open.
///
/// On AWS Lambda, only [messageBytes] applies, because API Gateway holds the sockets.
final class SocketLimits {
  /// Makes the limits.
  const SocketLimits({
    this.messageBytes = 64 * 1024,
    this.messagesPerSecond = 20,
    this.idle = const Duration(minutes: 10),
    this.ping = const Duration(seconds: 30),
    this.connections,
  });

  /// The maximum size of one message from the client, in bytes of UTF-8.
  ///
  /// On a server, a larger message closes the socket with `1009`. The server does not keep the bytes of the message.
  /// On Lambda, a larger message gets an `error` message with `PayloadTooLarge`, and the socket stays open.
  final int messageBytes;

  /// The maximum number of messages from one client in one second. A server closes a socket that sends more.
  final int messagesPerSecond;

  /// The time with no message after which a server closes the socket.
  final Duration idle;

  /// The time between two pings of a server.
  final Duration ping;

  /// The maximum number of open sockets in one server process, or `null` for no limit. The default is `null`.
  ///
  /// If the process already has this number of sockets, the engine refuses an open with `503`, `Unavailable` and the
  /// `Retry-After` of `RequestLimits.inFlightRetryAfter`. `RequestLimits.inFlight` does not count an open socket,
  /// because its request ends with the `101`. Each process counts its own sockets in its `LocalSockets`.
  final int? connections;

  @override
  String toString() =>
      'SocketLimits(message: $messageBytes, $messagesPerSecond/s, idle: $idle, ping: $ping, '
      'connections: ${connections ?? 'no limit'})';
}
