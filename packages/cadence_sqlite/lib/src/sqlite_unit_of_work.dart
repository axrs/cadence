/// The unit of work on a SQLite database: one transaction for each request.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'sqlite_database.dart';
import 'sqlite_tx.dart';

/// Begins one [SqliteTx] for each request, and binds the request dependencies [D] to it.
///
/// ```dart
/// final notesWork = SqliteUnitOfWork<NotesRoot, NotesDeps>(
///   database: (root) => root.database,
///   bind: (root, tx, work) => NotesDeps.bound(root, tx, work),
/// );
/// ```
///
/// A request with a safe method (`GET`, `HEAD` or `QUERY`) reads on the read connections, and does not wait. Any
/// other request waits for the write connection, holds it until the reply, and then commits or rolls back. Thus
/// two requests that write go one after the other.
final class SqliteUnitOfWork<R, D> implements UnitOfWork<R, D> {
  /// Makes the unit of work from the functions of the app.
  ///
  /// - [database]: gives the database of the root.
  /// - [bind]: makes the request dependencies, with stores that use the transaction. Give the work to each store.
  ///   The store calls `work.check()` before each statement.
  /// - [unbound]: makes the request dependencies with no transaction, for a route with `WorkScope.none`. It is
  ///   optional.
  /// - [queueTimeout]: the longest time that a request waits for the write connection.
  /// - [retry]: the attempts for a concurrent update. SQLite in one process has none, so the default is no retry.
  SqliteUnitOfWork({
    required SqliteDatabase Function(R root) database,
    required D Function(R root, SqliteTx transaction, Work<D> work) bind,
    D Function(R root)? unbound,
    Duration queueTimeout = const Duration(seconds: 5),
    RetryPolicy retry = const RetryPolicy.none(),
  }) : _work = TransactionUnitOfWork<R, D, SqliteTx>(
         begin: (root, options) => SqliteTx.begin(database(root), options, queueTimeout: queueTimeout),
         bind: bind,
         commit: (tx) => tx.commit(),
         rollback: (tx) => tx.rollback(),
         unbound: unbound,
         retry: retry,
       );

  final TransactionUnitOfWork<R, D, SqliteTx> _work;

  @override
  RetryPolicy get retry => _work.retry;

  @override
  D Function(R root)? get unbound => _work.unbound;

  @override
  Future<Checked<Work<D>>> begin(R root, {required String requestId, WorkOptions options = const WorkOptions()}) =>
      _work.begin(root, requestId: requestId, options: options);

  @override
  String toString() => 'SqliteUnitOfWork<$R, $D>';
}
