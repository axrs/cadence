/// The browser sessions in a SQLite table.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'sqlite_connection.dart';
import 'sqlite_database.dart';
import 'sqlite_tx.dart';

/// A [SessionStore] on the table `cadence_sessions`.
///
/// Each write is one statement in a transaction of its own, not in the transaction of the request. The authenticator
/// and the sign-in run inside the work of the request, but the store does not get the transaction of the work. The
/// writes of SQLite go one after the other, so a rotation is atomic. A read uses a read connection and does not wait
/// for a write.
///
/// Do not write a session in a route that writes with `SqliteUnitOfWork`. The work of the route holds the only write
/// connection, so the write of the session waits [queueTimeout] and gives `Unavailable`. A sign-in, a sign-out, and
/// the touch of `SessionAuthenticator` after `touchInterval` are writes.
///
/// Make the table with the file `lib/sql/sqlite/cadence_sessions.sql` of this package. Remove the sessions that
/// ended with `purge` in a scheduled job. The table keeps each time in microseconds since 1970 in UTC. If the table
/// came from version 0.3.0 or earlier, apply `lib/sql/sqlite/cadence_sessions_microseconds.sql` one time.
final class SqliteSessionStore implements SessionStore {
  /// Makes the store on the [database]. A write waits a maximum of [queueTimeout] for the write connection.
  const SqliteSessionStore(this.database, {this.queueTimeout = const Duration(seconds: 5)});

  /// The database.
  final SqliteDatabase database;

  /// The longest time that a write waits for the write connection.
  final Duration queueTimeout;

  static const _columns = 'hash, subject, data, created_at, touched_at, idle_us, expires_at';

  // The end of the idle time after a use at ?2. It is never after the absolute end.
  static const _idleEnd = 'MIN(?2 + idle_us, expires_at)';

  static const _create =
      '''
INSERT INTO cadence_sessions ($_columns, idle_expires_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
ON CONFLICT (hash) DO NOTHING
RETURNING 1 AS created''';

  static const _find = 'SELECT $_columns FROM cadence_sessions WHERE hash = ?1 AND idle_expires_at > ?2';

  static const _touch =
      '''
UPDATE cadence_sessions SET touched_at = ?2, idle_expires_at = $_idleEnd
WHERE hash = ?1 AND idle_expires_at > ?2
RETURNING 1 AS touched''';

  static const _rotate =
      '''
UPDATE cadence_sessions
SET hash = ?3, touched_at = ?2, idle_expires_at = $_idleEnd, data = COALESCE(?4, data)
WHERE hash = ?1 AND idle_expires_at > ?2
RETURNING $_columns''';

  static const _delete = 'DELETE FROM cadence_sessions WHERE hash = ?1';

  static const _purge = 'DELETE FROM cadence_sessions WHERE idle_expires_at <= ?1';

  @override
  Future<Checked<void>> create(Session session) async {
    final String data;
    switch (StoredData.toText(session.data)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        data = value;
    }
    final created = await _write(_create, [
      session.hash,
      session.subject,
      data,
      _us(session.createdAt),
      _us(session.touchedAt),
      session.idle.inMicroseconds,
      _us(session.expiresAt),
      _us(session.idleExpiresAt),
    ]);
    return created.andThen(
      (result) => result.rows.isEmpty ? Fail(Issues.single(SessionStore.sessionExists, source: .store)) : Checked.ok,
    );
  }

  @override
  Future<Checked<Session?>> find(SessionHash hash, {required DateTime now}) async =>
      (await database.read(_find, parameters: [hash, _us(now)])).map(_sessionOf);

  @override
  Future<Checked<bool>> touch(SessionHash hash, {required DateTime now}) async =>
      (await _write(_touch, [hash, _us(now)])).map((result) => result.rows.isNotEmpty);

  @override
  Future<Checked<Session?>> rotate(
    SessionHash hash,
    SessionHash newHash, {
    required DateTime now,
    Map<String, Object?>? data,
  }) async {
    String? json;
    if (data != null) {
      switch (StoredData.toText(data)) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(:final value):
          json = value;
      }
    }
    return (await _write(_rotate, [hash, _us(now), newHash, json])).map(_sessionOf);
  }

  @override
  Future<Checked<void>> delete(SessionHash hash) async => (await _write(_delete, [hash])).map((_) {});

  @override
  Future<Checked<int>> purge({required DateTime now}) async =>
      (await _write(_purge, [_us(now)])).map((result) => result.updatedRows);

  /// Runs one [sql] statement in a transaction of its own, and commits it. This method does not throw.
  Future<Checked<SqliteResult>> _write(String sql, List<Object?> parameters) async {
    final SqliteTx tx;
    switch (await SqliteTx.begin(database, const WorkOptions(readOnly: false), queueTimeout: queueTimeout)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        tx = value;
    }
    final result = await tx.execute(sql, parameters: parameters);
    return switch (await tx.commit()) {
      Fail(:final issues) => Fail(issues),
      Pass() => result,
    };
  }

  static int _us(DateTime time) => time.toUtc().microsecondsSinceEpoch;

  static DateTime _time(Object? us) => .fromMicrosecondsSinceEpoch(us! as int, isUtc: true);

  static Session? _sessionOf(SqliteResult result) => switch (result.rows.firstOrNull) {
    null => null,
    final row => .new(
      hash: SessionHash(row['hash']! as String),
      subject: row['subject']! as String,
      data: (StoredData.fromText(row['data'])! as Map).cast(),
      createdAt: _time(row['created_at']),
      touchedAt: _time(row['touched_at']),
      idle: Duration(microseconds: row['idle_us']! as int),
      expiresAt: _time(row['expires_at']),
    ),
  };

  @override
  String toString() => 'SqliteSessionStore(${database.path})';
}
