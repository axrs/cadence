/// The settings of the WebSocket endpoints of an app.
library;

import 'connection.dart';
import 'socket_sender.dart';

/// The settings of the WebSocket endpoints of an app, for `App.build(sockets:)`.
///
/// An app with a route of `Endpoint.socket` needs a [store] and a [sender]. If it has no store or no sender,
/// `App.build` fails.
///
/// ```dart
/// sockets: Sockets(store: InMemoryConnectionStore(), sender: LocalSockets()),
/// ```
final class Sockets {
  /// Makes the settings. With no [store], the app has no socket endpoints.
  const Sockets({this.store, this.sender});

  /// Keeps the state of the open connections, or `null` if the app has no socket endpoints.
  final ConnectionStore? store;

  /// Sends the messages of the effects to the open sockets. An app with a socket endpoint must give it. On a server,
  /// give the `LocalSockets` of the adapter.
  final SocketSender? sender;
}
