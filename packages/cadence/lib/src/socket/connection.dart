/// The connections of the WebSocket endpoints, and the store that keeps them.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../auth/identity.dart';

/// The id of a WebSocket connection.
///
/// On a server, the engine makes it at the open. On AWS Lambda, API Gateway gives it. The type is a view of the
/// text, so each read of a `String` also works.
extension type const ConnectionId(String value) implements String {}

/// The state of an open WebSocket connection.
///
/// The engine stores it at the open, and reads it for each message and the close. A handler keeps no state in
/// memory, so all that a later run needs is here.
final class SocketConnection {
  /// Makes the state of the connection [id] of the socket endpoint [endpoint].
  const SocketConnection({
    required this.id,
    required this.endpoint,
    required this.openedAt,
    this.subject,
    this.issuer,
    this.kind,
    this.scopes = const {},
    this.tenant,
    this.authenticatedAt,
    this.data = const {},
  });

  /// Makes the state of the connection [id] for the [identity] of the open, or for an anonymous open.
  factory SocketConnection.of(
    ConnectionId id, {
    required String endpoint,
    required DateTime openedAt,
    Identity? identity,
    Map<String, Object?> data = const {},
  }) => SocketConnection(
    id: id,
    endpoint: endpoint,
    openedAt: openedAt,
    subject: identity?.subject,
    issuer: identity?.issuer,
    kind: identity?.kind,
    scopes: identity?.scopes ?? const {},
    tenant: identity?.tenant,
    authenticatedAt: identity?.authenticatedAt,
    data: data,
  );

  /// The id of the connection.
  final ConnectionId id;

  /// The name of the socket endpoint.
  final String endpoint;

  /// The time of the open.
  final DateTime openedAt;

  /// The subject of the identity of the open, or `null` for an anonymous open.
  final String? subject;

  /// The issuer of the identity of the open, or `null`.
  final String? issuer;

  /// The kind of the credential of the open, or `null`.
  final CredentialKind? kind;

  /// The scopes of the identity of the open.
  final Set<String> scopes;

  /// The tenant of the identity of the open, or `null`.
  final String? tenant;

  /// The time of the authentication of the identity of the open, or `null`.
  final DateTime? authenticatedAt;

  /// The Data that the handler gave at the open. The engine does not change it.
  final Map<String, Object?> data;

  /// The identity of the open, or `null` for an anonymous open.
  ///
  /// It has no claims and no resolved user, because a store can keep the connection in a database. If a message needs a
  /// claim, give it in the [data] at the open.
  Identity? get identity => switch ((subject, issuer, kind)) {
    (final subject?, final issuer?, final kind?) => Identity(
      subject: subject,
      issuer: issuer,
      kind: kind,
      scopes: scopes,
      tenant: tenant,
      authenticatedAt: authenticatedAt,
    ),
    _ => null,
  };

  @override
  String toString() => 'SocketConnection($id, $endpoint)';
}

/// Keeps the state of the open WebSocket connections by their id.
///
/// Use `InMemoryConnectionStore` for one server process. A store for many processes or for AWS Lambda keeps the
/// connections in a database. The methods do not throw.
abstract interface class ConnectionStore {
  /// Stores the [connection]. A connection with the same id is replaced.
  Future<Checked<void>> put(SocketConnection connection);

  /// Gives the connection [id], or `null` if the store does not have it.
  Future<Checked<SocketConnection?>> find(ConnectionId id);

  /// Removes the connection [id]. The removal of a connection that the store does not have passes.
  Future<Checked<void>> remove(ConnectionId id);
}

/// A [ConnectionStore] in the memory of one process.
///
/// Use it for a server with one process, and in tests. The connections of a different process are not in it.
final class InMemoryConnectionStore implements ConnectionStore {
  /// Makes an empty store.
  InMemoryConnectionStore();

  final Map<ConnectionId, SocketConnection> _connections = {};

  /// The connections in the store.
  List<SocketConnection> get connections => List.unmodifiable(_connections.values);

  @override
  Future<Checked<void>> put(SocketConnection connection) async {
    _connections[connection.id] = connection;
    return Checked.ok;
  }

  @override
  Future<Checked<SocketConnection?>> find(ConnectionId id) async => Pass(_connections[id]);

  @override
  Future<Checked<void>> remove(ConnectionId id) async {
    _connections.remove(id);
    return Checked.ok;
  }
}
