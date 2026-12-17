/// The limits of the WebSocket connections.
library;

/// The limits of the WebSocket connections, in `RequestLimits.sockets`.
///
/// The `SocketRunner` checks [messageBytes]. The adapter of a server also checks [messageBytes] in the frames, and
/// checks [messagesPerSecond] and [idle]. It sends a ping each [ping] time.
final class SocketLimits {
  /// Makes the limits.
  const SocketLimits({
    this.messageBytes = 64 * 1024,
    this.messagesPerSecond = 20,
    this.idle = const Duration(minutes: 10),
    this.ping = const Duration(seconds: 30),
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

  @override
  String toString() => 'SocketLimits(message: $messageBytes, $messagesPerSecond/s, idle: $idle, ping: $ping)';
}
