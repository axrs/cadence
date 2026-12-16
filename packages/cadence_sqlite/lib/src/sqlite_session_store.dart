/// The browser sessions in a SQLite table.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'sqlite_connection.dart';
import 'sqlite_database.dart';
import 'sqlite_tx.dart';

/// A [SessionStore] on the table `cadence_sessions`.
///
/// If you give a [tx] that writes, each statement runs in that transaction. Give the transaction of the request in
/// `bind` of `SqliteUnitOfWork`, with `Sessions.withStore` and `SessionAuthenticator.storeOf`. Then a sign-in, a
/// sign-out and a touch use the write connection that the request holds. A rollback of the request also removes its
/// writes of sessions.
///
/// If you do not give a [tx], or the [tx] only reads, each write is one statement in a transaction of its own. Then
/// the write waits for the write connection. Do not use such a store in a work that writes: the work holds the only
/// write connection, so the write waits [queueTimeout] and gives `Unavailable`. A read uses a read connection.
///
/// Make the table with the file `lib/sql/sqlite/cadence_sessions.sql` of this package. Remove the sessions that
/// ended with `purge` in a scheduled job. The table keeps each time in microseconds since 1970 in UTC. If the table
/// came from version 0.3.0 or earlier, apply `lib/sql/sqlite/cadence_sessions_microseconds.sql` one time.
final class SqliteSessionStore implements SessionStore {
  /// Makes the store on the [database], in the transaction [tx] if you give one.
  ///
  /// A write outside [tx] waits a maximum of [queueTimeout] for the write connection.
  const SqliteSessionStore(this.database, {this.tx, this.queueTimeout = const Duration(seconds: 5)});

  /// The database.
  final SqliteDatabase database;

  /// The transaction of the request, or `null`. The store uses it only if it writes and is open.
  final SqliteTx? tx;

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
  Future<Checked<Session?>> find(SessionHash hash, {required DateTime now}) async => switch (_open) {
    final tx? => (await tx.execute(_find, parameters: [hash, _us(now)])).map(_sessionOf),
    null => (await database.read(_find, parameters: [hash, _us(now)])).map(_sessionOf),
  };

  /// Writes the time of the use of the session.
  ///
  /// If the [tx] only reads, the method does not write, and gives `true`. A request that only reads must not wait
  /// for the write connection. Thus the time of the last use can be older than the use, until a request that writes.
  @override
  Future<Checked<bool>> touch(SessionHash hash, {required DateTime now}) async {
    if (tx case final tx? when !tx.writes && !tx.closed) return const Pass(true);
    return (await _write(_touch, [hash, _us(now)])).map((result) => result.rows.isNotEmpty);
  }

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

  /// The [tx], if it writes and is open. Else `null`.
  SqliteTx? get _open => switch (tx) {
    final tx? when tx.writes && !tx.closed => tx,
    _ => null,
  };

  /// Runs one [sql] statement in the open [tx]. If there is no open [tx], runs it in a transaction of its own, and
  /// commits it. This method does not throw.
  Future<Checked<SqliteResult>> _write(String sql, List<Object?> parameters) async => switch (_open) {
    final tx? => tx.execute(sql, parameters: parameters),
    null => _writeAlone(sql, parameters),
  };

  /// Runs one [sql] statement in a transaction of its own, and commits it. This method does not throw.
  Future<Checked<SqliteResult>> _writeAlone(String sql, List<Object?> parameters) async {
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
  String toString() => 'SqliteSessionStore(${database.path}${_open == null ? '' : ', in the transaction'})';
}
