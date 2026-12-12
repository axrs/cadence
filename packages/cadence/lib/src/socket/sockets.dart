/// The settings of the WebSocket endpoints of an app.
library;

import 'connection.dart';

/// The settings of the WebSocket endpoints of an app, for `App.build(sockets:)`.
///
/// An app with a route of `Endpoint.socket` needs a [store]. If it has none, `App.build` fails.
///
/// ```dart
/// sockets: Sockets(store: InMemoryConnectionStore()),
/// ```
final class Sockets {
  /// Makes the settings. With no [store], the app has no socket endpoints.
  const Sockets({this.store});

  /// Keeps the state of the open connections, or `null` if the app has no socket endpoints.
  final ConnectionStore? store;
}
