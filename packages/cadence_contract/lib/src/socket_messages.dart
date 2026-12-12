/// The contracts of the messages of a WebSocket endpoint.
library;

import 'contract.dart';

/// The contracts of the messages of a socket endpoint.
///
/// The client sends [In] messages, and the server sends [Out] messages. Each message is one text frame with the JSON
/// of the message. Put the value in the contracts package of the app, so that a client can share it.
///
/// ```dart
/// const chatMessages = SocketMessages<IncomingChat, OutgoingChat>(
///   incoming: IncomingChat.contract,
///   outgoing: OutgoingChat.contract,
/// );
/// ```
final class SocketMessages<In, Out> {
  /// Makes the contracts of the messages: [incoming] reads each message of the client, and [outgoing] writes each
  /// message of the server.
  const SocketMessages({required this.incoming, required this.outgoing});

  /// The contract that reads each message of the client.
  final Contract<In> incoming;

  /// The contract that writes each message of the server.
  final Contract<Out> outgoing;

  @override
  String toString() => 'SocketMessages(${incoming.name}, ${outgoing.name})';
}
