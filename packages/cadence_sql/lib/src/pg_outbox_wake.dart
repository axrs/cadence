/// The signal that an outbox entry committed in Postgres, from `LISTEN cadence_outbox`.
library;

import 'dart:async';

import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:postgres/postgres.dart';

/// Listens to the channel `cadence_outbox` on its own connection, and gives an event for each notification.
///
/// `PgOutboxStore.append` sends a notification in the transaction of a request, and Postgres delivers it at the
/// commit. Give [signals] to `RelayOptions(wake:)`. Then the relay claims a new entry at once, not at its next poll.
///
/// ```dart
/// final wake = (await PgOutboxWake.open(endpoint)).valueOrNull!;
/// await serveShelf(app, relay: RelayOptions(idle: Duration(seconds: 5), wake: wake.signals));
/// ```
///
/// A notification can be lost, for example when the connection closes. The relay then finds the entry at its poll.
/// If the connection closes, the wake opens a new connection after [reconnectAfter], until [close].
final class PgOutboxWake {
  PgOutboxWake._(this.endpoint, this.settings, this.reconnectAfter);

  /// Opens the connection, and starts to listen.
  ///
  /// The default [sslMode] is [SslMode.require]. Use [SslMode.disable] only for a database on the local machine. If
  /// the connection does not open, the result is a `Fail` with `UpstreamFailed`. This method does not throw.
  static Future<Checked<PgOutboxWake>> open(
    Endpoint endpoint, {
    SslMode sslMode = .require,
    Duration reconnectAfter = const Duration(seconds: 5),
  }) async {
    final wake = PgOutboxWake._(endpoint, ConnectionSettings(sslMode: sslMode), reconnectAfter);
    return switch (await wake._connect()) {
      Fail(:final issues) => Fail(issues),
      Pass() => Pass(wake),
    };
  }

  /// The channel of the notifications.
  static const channel = 'cadence_outbox';

  /// The database.
  final Endpoint endpoint;

  /// The settings of the connection.
  final ConnectionSettings settings;

  /// How long the wake waits before it opens a new connection.
  final Duration reconnectAfter;

  final _signals = StreamController<void>.broadcast();
  Connection? _connection;
  bool _closed = false;

  /// An event for each notification. The stream has more than one listener.
  Stream<void> get signals => _signals.stream;

  /// Whether the connection is open now.
  bool get listening => _connection?.isOpen ?? false;

  Future<Checked<void>> _connect() async {
    Connection? connection;
    try {
      connection = await Connection.open(endpoint, settings: settings);
      connection.channels[channel].listen((_) => _signals.add(null));
      // The subscription sends `LISTEN`. This statement comes after it, so the wake listens when it completes.
      await connection.execute('SELECT 1');
      _connection = connection;
      unawaited(connection.closed.then((_) => _reconnect()));
      return Checked.ok;
    } on Object catch (error) {
      await _closeQuietly(connection);
      return Fail(Issues.single(UpstreamFailed('postgres', cause: error)));
    }
  }

  static Future<void> _closeQuietly(Connection? connection) async {
    try {
      await connection?.close();
    } on Object {
      // The connection is closed or broken. Nothing remains to do.
    }
  }

  Future<void> _reconnect() async {
    while (!_closed) {
      await Future<void>.delayed(reconnectAfter);
      if (_closed) return;
      if (await _connect() case Pass()) {
        // Entries can have committed while the connection was closed. Tell the relay to claim.
        _signals.add(null);
        // The `return` stops the loop. Without it, the loop connects again.
        // ignore: avoid-unnecessary-return
        return;
      }
    }
  }

  /// Closes the connection and the stream of [signals]. This method does not throw.
  Future<void> close() async {
    _closed = true;
    await _closeQuietly(_connection);
    await _signals.close();
  }
}
