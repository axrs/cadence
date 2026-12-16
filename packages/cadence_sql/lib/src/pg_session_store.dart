/// The browser sessions in a Postgres table.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:postgres/postgres.dart' hide Session;

import 'pg_pool.dart';

/// A [SessionStore] on the table `cadence_sessions`.
///
/// If you give a [tx] that writes, each statement runs in that transaction. Give the transaction of the request in
/// the `bind` of the unit of work, with `Sessions.withStore`. Then a sign-in uses the connection of the request, and a
/// rollback of the request also removes the new session.
///
/// If you do not give a [tx], or the [tx] only reads or is closed, each statement runs in a transaction of its own.
/// That transaction waits a maximum of `PgPool.acquireTimeout` for a connection, and then gives `Unavailable`. A
/// rotation is one `UPDATE` of the key. Of two rotations at the same time, the second waits for the row, and then
/// does not find the old hash.
///
/// Make the table with the file `lib/sql/postgres/cadence_sessions.sql` of this package. Remove the sessions that
/// ended with `purge` in a scheduled job.
final class PgSessionStore implements SessionStore {
  /// Makes the store on the [pool], in the transaction [tx] if you give one.
  const PgSessionStore(this.pool, {this.tx});

  /// The pool of the database.
  final PgPool pool;

  /// The transaction of the request, or `null`.
  final PgTx? tx;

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

  /// Runs one statement in the open [tx], or else in a transaction of its own. This method does not throw.
  ///
  /// A key that exists gives `SessionStore.sessionExists`. Each other failure of a statement gives `UpstreamFailed`.
  Future<Checked<Result>> _run(Sql statement, Map<String, Object?> parameters) async {
    final ran = switch (_open) {
      final tx? => await tx.execute(statement, parameters: parameters),
      null => await _alone(statement, parameters),
    };
    return ran.mapIssues(_storeIssues);
  }

  /// The [tx], if it is open and does not only read. Else `null`.
  PgTx? get _open => switch (tx) {
    final tx? when !tx.closed && tx.options.readOnly != true => tx,
    _ => null,
  };

  /// Runs one statement in a transaction of its own, which waits for a connection of the [pool].
  Future<Checked<Result>> _alone(Sql statement, Map<String, Object?> parameters) async {
    switch (await pool.begin(const WorkOptions(), lazy: false)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: final alone):
        final ran = await alone.execute(statement, parameters: parameters);
        final ended = ran is Pass ? await alone.commit() : await alone.rollback();
        return ended.andThen((_) => ran);
    }
  }

  /// Changes the error of a statement into the issue of the store.
  ///
  /// A key that exists gives `SessionStore.sessionExists`. Each other error gives `UpstreamFailed`. The issues of the
  /// pool, for example `Unavailable`, stay as they are.
  static Issues _storeIssues(Issues issues) {
    final [first, ...rest] = [for (final issue in issues) _storeIssue(issue)];
    return Issues.of(first, rest: rest);
  }

  static Issue _storeIssue(Issue issue) => switch (issue.kind) {
    Unexpected(error: ServerException(code: _uniqueViolation)) => Issue(SessionStore.sessionExists, source: .store),
    Unexpected(:final error) => Issue(UpstreamFailed('postgres', cause: error)),
    _ => issue,
  };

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
