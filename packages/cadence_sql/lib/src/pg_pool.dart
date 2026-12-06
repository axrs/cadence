/// A pool of Postgres connections, and the transaction of one work.
library;

import 'dart:async';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:postgres/postgres.dart';

/// A pool of Postgres connections. Each work gets one transaction from it with [begin].
///
/// Keep one pool in the root of the app. Do not give the pool to the request dependencies: only the unit of work
/// uses it.
final class PgPool {
  /// Makes the pool from a [pool] of `package:postgres`.
  ///
  /// A statement or a commit that fails with an error code in [concurrentUpdates] gives a `Fail` with
  /// `UnitOfWork.concurrentUpdate`. Then the engine runs the request again. The default codes are the
  /// serialization failure and the deadlock.
  ///
  /// If a transaction gets no connection in [acquireTimeout], its statement gives a `Fail` with `Unavailable`. The
  /// response is then `503` with `Retry-After`.
  PgPool(
    this.pool, {
    this.concurrentUpdates = PgErrors.concurrentUpdates,
    this.acquireTimeout = const Duration(seconds: 5),
  });

  /// Makes a pool of [maxConnections] connections at most to the database at [endpoint].
  ///
  /// The [sslMode] is [SslMode.require] by default. Use [SslMode.disable] only for a database on the local machine.
  PgPool.endpoint(
    Endpoint endpoint, {
    int maxConnections = 10,
    SslMode sslMode = .require,
    this.concurrentUpdates = PgErrors.concurrentUpdates,
    this.acquireTimeout = const Duration(seconds: 5),
  }) : pool = Pool<Object?>.withEndpoints([
         endpoint,
       ], settings: PoolSettings(maxConnectionCount: maxConnections, sslMode: sslMode));

  /// The pool of `package:postgres`.
  final Pool<Object?> pool;

  /// The error codes of Postgres that give `UnitOfWork.concurrentUpdate`.
  final Set<String> concurrentUpdates;

  /// The longest time that a transaction waits for a free connection.
  final Duration acquireTimeout;

  /// The time that the client waits before it tries again, if the pool has no free connection.
  static const retryAfter = Duration(seconds: 1);

  /// Begins a transaction with the isolation, the read-only mode and the timeout of the [options].
  ///
  /// If [lazy] is `true`, the transaction does not take a connection before its first statement. Then a request
  /// that does not use the database costs nothing. If [lazy] is `false`, the transaction begins now. If it cannot
  /// begin, the result is a `Fail`. This method does not throw.
  Future<Checked<PgTx>> begin(WorkOptions options, {bool lazy = true}) async {
    final transaction = PgTx._(this, options);
    if (lazy) return Pass(transaction);
    return switch (await transaction._connection()) {
      Fail(:final issues) => Fail(issues),
      Pass() => Pass(transaction),
    };
  }

  /// Closes each connection of the pool. Do not begin a transaction after this call.
  Future<void> close() => pool.close();

  @override
  String toString() => 'PgPool';
}

/// The transaction of one work on one Postgres connection.
///
/// The transaction takes a connection from the pool before its first statement. It keeps the connection until
/// [commit] or [rollback]. Statements that you run at the same time go one after the other on the connection, in
/// the same transaction.
final class PgTx {
  PgTx._(this._pool, this.options);

  final PgPool _pool;

  /// The options of the work: the isolation, the read-only mode and the timeout of each statement.
  final WorkOptions options;

  Future<Checked<Connection>>? _opened;
  final _release = Completer<void>();
  Future<void>? _held;
  bool _closed = false;

  /// Whether the transaction has a connection, or tried to get one.
  bool get begun => _opened != null;

  /// Whether [commit] or [rollback] was called.
  bool get closed => _closed;

  /// Runs the [query] with the [parameters] in the transaction.
  ///
  /// The [query] is a `String` or an `Sql` of `package:postgres`. If the statement fails, the result is a `Fail`,
  /// and the transaction can only roll back. This method does not throw.
  Future<Checked<Result>> execute(Object query, {Object? parameters}) async {
    if (_closed) return _closedFail();
    switch (await _connection()) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: final connection):
        try {
          return Pass(await connection.execute(query, parameters: parameters));
        } on Object catch (error, stackTrace) {
          return _fail(error, stackTrace);
        }
    }
  }

  /// Makes the changes of the transaction permanent, and gives the connection back to the pool.
  ///
  /// If a statement of the transaction failed, the transaction rolls back and the result is a `Fail`. If the
  /// transaction did not run a statement, the method does nothing. This method does not throw.
  Future<Checked<void>> commit() => _close(commit: true);

  /// Discards the changes of the transaction, and gives the connection back to the pool. This method does not
  /// throw.
  ///
  /// If the database cannot roll back, gives a `Fail`.
  Future<Checked<void>> rollback() => _close(commit: false);

  Future<Checked<void>> _close({required bool commit}) async {
    if (_closed) return _closedFail();
    _closed = true;
    final opened = _opened;
    if (opened == null) return Checked.ok;
    switch (await opened) {
      case Fail(:final issues):
        // The transaction did not begin, and has no connection. Do not wait for the pool. A commit must not tell
        // that the changes are permanent.
        _release.complete();
        return commit ? Fail(issues) : Checked.ok;
      case Pass(value: final connection):
        try {
          return await _end(connection, commit: commit);
        } finally {
          _release.complete();
          await _held;
        }
    }
  }

  /// Ends the transaction on the [connection] with `COMMIT` if [commit] is `true`, else with `ROLLBACK`.
  ///
  /// After a failed statement, a commit does a rollback, and gives a `Fail`.
  Future<Checked<void>> _end(Connection connection, {required bool commit}) async {
    if (commit && connection.transactionStatus == .error) {
      // Postgres does a rollback for a `COMMIT` after a failed statement, and does not give an error.
      await _run(connection, 'ROLLBACK');
      return Fail(Issues.single(Unexpected(StateError('A statement failed. The transaction rolled back.'))));
    }
    return _run(connection, commit ? 'COMMIT' : 'ROLLBACK');
  }

  Future<Checked<Connection>> _connection() => _opened ??= _open();

  Future<Checked<Connection>> _open() {
    final opened = Completer<Checked<Connection>>();
    final unavailable = Fail<Connection>(Issues.single(const Unavailable(retryAfter: PgPool.retryAfter)));
    // If the pool gives no connection in time, do not wait more. The pool gives the connection back when it comes.
    final timer = Timer(_pool.acquireTimeout, () => opened.complete(unavailable));
    _held = _hold(opened, timer, unavailable);
    return opened.future;
  }

  /// Asks the pool for a connection, and begins the transaction on it. Completes [opened] with the result.
  ///
  /// The connection stays held until the commit or the rollback. If the pool gives no connection, completes
  /// [opened] with [unavailable].
  Future<void> _hold(Completer<Checked<Connection>> opened, Timer timer, Fail<Connection> unavailable) => _pool.pool
      .withConnection((connection) async {
        timer.cancel();
        if (opened.isCompleted) return;
        final begun = await _begin(connection);
        opened.complete(begun);
        // Keep the connection until the commit or the rollback. If the transaction did not begin, the pool closes
        // the connection.
        if (begun is Pass) await _release.future;
      })
      .then<void>(
        (_) {},
        onError: (Object error, StackTrace stackTrace) {
          // The pool did not give a connection.
          timer.cancel();
          if (!opened.isCompleted) opened.complete(unavailable);
        },
      );

  Future<Checked<Connection>> _begin(Connection connection) async {
    final timeout = options.timeout;
    final begun = await _run(connection, beginStatement(options));
    if (begun case Fail(:final issues)) return Fail(issues);
    if (timeout == null) return Pass(connection);
    return (await _run(connection, timeoutStatement(timeout))).map((_) => connection);
  }

  Future<Checked<void>> _run(Connection connection, String statement) async {
    try {
      await connection.execute(statement, ignoreRows: true);
      return Checked.ok;
    } on Object catch (error, stackTrace) {
      return _fail(error, stackTrace);
    }
  }

  Fail<T> _fail<T>(Object error, StackTrace stackTrace) => .new(
    Issues.single(switch (error) {
      ServerException(:final code?) when _pool.concurrentUpdates.contains(code) => UnitOfWork.concurrentUpdate,
      _ => Unexpected(error, stackTrace),
    }),
  );

  static Checked<T> _closedFail<T>() =>
      Fail(Issues.single(Unexpected(StateError('The transaction is closed. It does not accept statements.'))));

  @override
  String toString() => 'PgTx(${_closed ? 'closed' : (begun ? 'begun' : 'lazy')})';
}

/// The error codes of Postgres that the unit of work uses.
abstract final class PgErrors {
  /// `40001`: the database cannot make the transaction serializable. Run the transaction again.
  static const serializationFailure = '40001';

  /// `40P01`: the transaction and another transaction wait for each other. The database stopped this transaction.
  static const deadlockDetected = '40P01';

  /// The codes for which the engine runs the request again: [serializationFailure] and [deadlockDetected].
  static const concurrentUpdates = {serializationFailure, deadlockDetected};
}

/// The `BEGIN` statement for the isolation and the read-only mode of the [options].
String beginStatement(WorkOptions options) => [
  'BEGIN',
  switch (options.isolation) {
    null => null,
    .readCommitted => 'ISOLATION LEVEL READ COMMITTED',
    .repeatableRead => 'ISOLATION LEVEL REPEATABLE READ',
    .serializable => 'ISOLATION LEVEL SERIALIZABLE',
  },
  switch (options.readOnly) {
    null => null,
    true => 'READ ONLY',
    false => 'READ WRITE',
  },
].nonNulls.join(' ');

/// The statement that sets the [timeout] of each statement in the transaction.
///
/// For Postgres, `0` is no limit. Thus a timeout below 1 ms becomes 1 ms.
String timeoutStatement(Duration timeout) {
  final milliseconds = timeout.inMilliseconds < 1 ? 1 : timeout.inMilliseconds;
  return 'SET LOCAL statement_timeout = $milliseconds';
}
