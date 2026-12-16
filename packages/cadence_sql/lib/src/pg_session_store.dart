/// The browser sessions in a Postgres table.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:postgres/postgres.dart' hide Session;

import 'pg_pool.dart';

/// A [SessionStore] on the table `cadence_sessions`.
///
/// Each method runs one statement on a connection of the [pool], not in the transaction of the request. The
/// authenticator and the sign-in run inside the work of the request, but the store does not get the transaction of the
/// work. Thus a request can use two connections at the same time: give the pool more than one connection. A rotation is
/// one `UPDATE` of the key. Of two rotations at the same time, the second waits for the row, and then does not find the
/// old hash.
///
/// Make the table with the file `lib/sql/postgres/cadence_sessions.sql` of this package. Remove the sessions that
/// ended with `purge` in a scheduled job.
final class PgSessionStore implements SessionStore {
  /// Makes the store on the [pool].
  const PgSessionStore(this.pool);

  /// The pool of the database.
  final PgPool pool;

  static const _columns = 'hash, subject, data, created_at, touched_at, idle_ms, expires_at';

  // The end of the idle time after a use at @now. It is never after the absolute end.
  static const _idleEnd = "LEAST(@now::timestamptz + idle_ms * interval '1 millisecond', expires_at)";

  static final _create = Sql.named('''
INSERT INTO cadence_sessions ($_columns, idle_expires_at)
VALUES (@hash, @subject, @data:jsonb, @createdAt, @touchedAt, @idleMs, @expiresAt, @idleExpiresAt)''');

  static final _find = Sql.named(
    'SELECT $_columns FROM cadence_sessions WHERE hash = @hash AND idle_expires_at > @now',
  );

  static final _touch = Sql.named('''
UPDATE cadence_sessions SET touched_at = @now, idle_expires_at = $_idleEnd
WHERE hash = @hash AND idle_expires_at > @now
RETURNING 1''');

  static final _rotate = Sql.named('''
UPDATE cadence_sessions
SET hash = @newHash, touched_at = @now, idle_expires_at = $_idleEnd, data = COALESCE(@data:jsonb, data)
WHERE hash = @hash AND idle_expires_at > @now
RETURNING $_columns''');

  static final _delete = Sql.named('DELETE FROM cadence_sessions WHERE hash = @hash');

  static final _purge = Sql.named('DELETE FROM cadence_sessions WHERE idle_expires_at <= @now');

  /// The error code of Postgres for a row with a key that exists.
  static const _uniqueViolation = '23505';

  @override
  Future<Checked<void>> create(Session session) async {
    final Object? data;
    switch (StoredData.toJson(session.data)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        data = value;
    }
    return (await _run(_create, {
      'hash': session.hash,
      'subject': session.subject,
      'data': data,
      'createdAt': session.createdAt.toUtc(),
      'touchedAt': session.touchedAt.toUtc(),
      'idleMs': session.idle.inMilliseconds,
      'expiresAt': session.expiresAt.toUtc(),
      'idleExpiresAt': session.idleExpiresAt.toUtc(),
    })).map((_) {});
  }

  @override
  Future<Checked<Session?>> find(SessionHash hash, {required DateTime now}) async =>
      (await _run(_find, {'hash': hash, 'now': now.toUtc()})).map(_sessionOf);

  @override
  Future<Checked<bool>> touch(SessionHash hash, {required DateTime now}) async =>
      (await _run(_touch, {'hash': hash, 'now': now.toUtc()})).map((rows) => rows.isNotEmpty);

  @override
  Future<Checked<Session?>> rotate(
    SessionHash hash,
    SessionHash newHash, {
    required DateTime now,
    Map<String, Object?>? data,
  }) async {
    Object? json;
    if (data != null) {
      switch (StoredData.toJson(data)) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(:final value):
          json = value;
      }
    }
    return (await _run(_rotate, {
      'hash': hash,
      'newHash': newHash,
      'now': now.toUtc(),
      'data': json,
    })).map(_sessionOf);
  }

  @override
  Future<Checked<void>> delete(SessionHash hash) async => (await _run(_delete, {'hash': hash})).map((_) {});

  @override
  Future<Checked<int>> purge({required DateTime now}) async =>
      (await _run(_purge, {'now': now.toUtc()})).map((result) => result.affectedRows);

  /// Runs one statement on the pool. This method does not throw.
  ///
  /// A key that exists gives `Conflict`. Each other failure gives `UpstreamFailed`.
  Future<Checked<Result>> _run(Sql statement, Map<String, Object?> parameters) async {
    try {
      return Pass(await pool.pool.execute(statement, parameters: parameters));
    } on Object catch (error) {
      if (error is ServerException && error.code == _uniqueViolation) {
        return Fail(Issues.single(SessionStore.sessionExists, source: .store));
      }
      return Fail(Issues.single(UpstreamFailed('postgres', cause: error)));
    }
  }

  static Session? _sessionOf(Result rows) => rows.map(_rowOf).firstOrNull;

  static Session _rowOf(ResultRow row) {
    final [hash, subject, data, createdAt, touchedAt, idle, expiresAt] = row;
    return .new(
      hash: SessionHash(hash! as String),
      subject: subject! as String,
      data: (data! as Map).cast(),
      createdAt: (createdAt! as DateTime).toUtc(),
      touchedAt: (touchedAt! as DateTime).toUtc(),
      idle: Duration(milliseconds: idle! as int),
      expiresAt: (expiresAt! as DateTime).toUtc(),
    );
  }

  @override
  String toString() => 'PgSessionStore';
}
