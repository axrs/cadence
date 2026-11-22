/// The browser sessions in a SQLite table.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'json_data.dart';
import 'sqlite_connection.dart';
import 'sqlite_database.dart';
import 'sqlite_tx.dart';

/// A [SessionStore] on the table `cadence_sessions`.
///
/// Each write is one statement in a transaction of its own, not in the work of a request, because the authenticator
/// runs before the work. The writes of SQLite go one after the other, so a rotation is atomic. A read uses a read
/// connection and does not wait for a write.
///
/// Make the table with the file `lib/sql/sqlite/cadence_sessions.sql` of this package. Remove the sessions that
/// ended with `purge` in a scheduled job.
final class SqliteSessionStore implements SessionStore {
  /// Makes the store on the [database]. A write waits a maximum of [queueTimeout] for the write connection.
  const SqliteSessionStore(this.database, {this.queueTimeout = const Duration(seconds: 5)});

  /// The database.
  final SqliteDatabase database;

  /// The longest time that a write waits for the write connection.
  final Duration queueTimeout;

  static const _columns = 'hash, subject, data, created_at, touched_at, idle_ms, expires_at';

  // The end of the idle time after a use at ?2. It is never after the absolute end.
  static const _idleEnd = 'MIN(?2 + idle_ms, expires_at)';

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
    switch (jsonText(session.data)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        data = value;
    }
    final created = await _write(_create, [
      session.hash,
      session.subject,
      data,
      _ms(session.createdAt),
      _ms(session.touchedAt),
      session.idle.inMilliseconds,
      _ms(session.expiresAt),
      _ms(session.idleExpiresAt),
    ]);
    return created.andThen(
      (result) => result.rows.isEmpty
          ? Fail(Issues.single(const Conflict(reason: 'session_exists'), source: .store))
          : Checked.ok,
    );
  }

  @override
  Future<Checked<Session?>> find(String hash, {required DateTime now}) async =>
      (await database.read(_find, [hash, _ms(now)])).map(_sessionOf);

  @override
  Future<Checked<bool>> touch(String hash, {required DateTime now}) async =>
      (await _write(_touch, [hash, _ms(now)])).map((result) => result.rows.isNotEmpty);

  @override
  Future<Checked<Session?>> rotate(
    String hash,
    String newHash, {
    required DateTime now,
    Map<String, Object?>? data,
  }) async {
    String? json;
    if (data != null) {
      switch (jsonText(data)) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(:final value):
          json = value;
      }
    }
    return (await _write(_rotate, [hash, _ms(now), newHash, json])).map(_sessionOf);
  }

  @override
  Future<Checked<void>> delete(String hash) async => (await _write(_delete, [hash])).map((_) {});

  @override
  Future<Checked<int>> purge({required DateTime now}) async =>
      (await _write(_purge, [_ms(now)])).map((result) => result.updatedRows);

  /// Runs one [sql] statement in a transaction of its own, and commits it. This method does not throw.
  Future<Checked<SqliteResult>> _write(String sql, List<Object?> parameters) async {
    final SqliteTx tx;
    switch (await SqliteTx.begin(database, const WorkOptions(readOnly: false), queueTimeout: queueTimeout)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        tx = value;
    }
    final result = await tx.execute(sql, parameters);
    return switch (await tx.commit()) {
      Fail(:final issues) => Fail(issues),
      Pass() => result,
    };
  }

  static int _ms(DateTime time) => time.millisecondsSinceEpoch;

  static DateTime _time(Object? ms) => DateTime.fromMillisecondsSinceEpoch(ms! as int, isUtc: true);

  static Session? _sessionOf(SqliteResult result) => switch (result.rows.firstOrNull) {
    null => null,
    final row => Session(
      hash: row['hash']! as String,
      subject: row['subject']! as String,
      data: (fromJsonText(row['data'])! as Map).cast<String, Object?>(),
      createdAt: _time(row['created_at']),
      touchedAt: _time(row['touched_at']),
      idle: Duration(milliseconds: row['idle_ms']! as int),
      expiresAt: _time(row['expires_at']),
    ),
  };

  @override
  String toString() => 'SqliteSessionStore(${database.path})';
}
