/// The transaction of one work on a SQLite database.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'sqlite_connection.dart';
import 'sqlite_database.dart';

/// The transaction of one work on a SQLite database.
///
/// Get it from `SqliteDatabase.begin`. A transaction that writes holds the write connection from its begin until
/// [commit] or [rollback]. A read-only transaction runs each statement on a read connection, and does not wait.
final class SqliteTx {
  SqliteTx._(this._database, this.options, {required this.writes});

  final SqliteDatabase _database;

  /// The options of the work.
  final WorkOptions options;

  /// Whether the transaction holds the write connection. If `false`, the transaction only reads.
  final bool writes;

  bool _closed = false;
  bool _failed = false;

  /// Whether [commit] or [rollback] was called.
  bool get closed => _closed;

  /// The time that the client waits before it tries again, if a write waits too long in the queue.
  static const retryAfter = Duration(seconds: 1);

  /// Begins a transaction on the [database] with the [options] of the work.
  ///
  /// If the options are read-only, the transaction does not wait, and runs its statements on the read connections.
  /// Each statement then sees the data of the last commit before it started. If not, the transaction waits in the
  /// queue of the write connection, and then runs `BEGIN IMMEDIATE`.
  ///
  /// The time in the queue is [queueTimeout] at most, and the timeout of the [options] at most. The engine makes
  /// that timeout end at the deadline of the request, so the wait counts in the time of the request. If the time
  /// passes, the result is a `Fail` with `Unavailable`, and the response is `503` with `Retry-After`. This method
  /// does not throw.
  static Future<Checked<SqliteTx>> begin(
    SqliteDatabase database,
    WorkOptions options, {
    required Duration queueTimeout,
  }) async {
    if (options.readOnly ?? false) return Pass(SqliteTx._(database, options, writes: false));
    final limit = options.timeout;
    final wait = limit != null && limit < queueTimeout ? limit : queueTimeout;
    final queue = database.writeQueue;
    if (!await queue.take(wait)) return Fail(Issues.single(const Unavailable(retryAfter: retryAfter)));
    final begun = await database.writer.execute('BEGIN IMMEDIATE');
    if (begun case Fail(:final issues)) {
      queue.release();
      return Fail(issues);
    }
    return Pass(SqliteTx._(database, options, writes: true));
  }

  /// Runs one [sql] statement with the [parameters] in the transaction, and gives its rows.
  ///
  /// If the statement fails, the result is a `Fail`, and the transaction can only roll back. This method does not
  /// throw.
  Future<Checked<SqliteResult>> execute(String sql, {List<Object?> parameters = const []}) async {
    if (_closed) return _closedFail();
    final result = writes
        ? await _database.writer.execute(sql, parameters: parameters)
        : await _database.read(sql, parameters: parameters);
    if (result is Fail) _failed = true;
    return result;
  }

  /// Makes the changes of the transaction permanent, and gives the write connection to the next transaction.
  ///
  /// If a statement of the transaction failed, the transaction rolls back and the result is a `Fail`. This method
  /// does not throw.
  Future<Checked<void>> commit() async {
    if (_closed) return _closedFail();
    _closed = true;
    if (!writes) return Checked.ok;
    try {
      if (_failed) {
        await _database.writer.execute('ROLLBACK');
        return Fail(Issues.single(Unexpected(StateError('A statement failed. The transaction rolled back.'))));
      }
      final committed = await _database.writer.execute('COMMIT');
      if (committed is Pass) return Checked.ok;
      // The changes are not permanent. Roll back, so that the next transaction can begin.
      await _database.writer.execute('ROLLBACK');
      return Fail(committed.issuesOrNull!);
    } finally {
      _database.writeQueue.release();
    }
  }

  /// Discards the changes of the transaction, and gives the write connection to the next transaction. This method
  /// does not throw.
  ///
  /// If the database cannot roll back, gives a `Fail`.
  Future<Checked<void>> rollback() async {
    if (_closed) return _closedFail();
    _closed = true;
    if (!writes) return Checked.ok;
    try {
      return switch (await _database.writer.execute('ROLLBACK')) {
        Fail(:final issues) => Fail(issues),
        Pass() => Checked.ok,
      };
    } finally {
      _database.writeQueue.release();
    }
  }

  static Checked<T> _closedFail<T>() =>
      Fail(Issues.single(Unexpected(StateError('The transaction is closed. It does not accept statements.'))));

  @override
  String toString() => 'SqliteTx(${writes ? 'writes' : 'reads'}, ${_closed ? 'closed' : 'open'})';
}
