/// The unit of work for a SQL database: one transaction for each request.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// Begins one SQL transaction [Tx] for each request, and binds the request dependencies [D] to it.
///
/// ```dart
/// final shopWork = PgUnitOfWork<ShopRoot, ShopDeps, PgTx>(
///   begin: (root, options) => root.pool.begin(options),
///   bind: (root, tx, work) => ShopDeps.bound(root, tx, work),
///   commit: (tx) => tx.commit(),
///   rollback: (tx) => tx.rollback(),
/// );
/// ```
///
/// `PgPool.begin` is lazy by default. Then a request that does not use the database takes no connection.
final class PgUnitOfWork<R, D, Tx> implements UnitOfWork<R, D> {
  /// Makes the unit of work from the functions of the app.
  ///
  /// - [begin]: begins a transaction with the isolation, the read-only mode and the timeout of the options.
  /// - [bind]: makes the request dependencies, with stores that use the transaction. Give the work to each store.
  ///   The store calls `work.check()` before each statement.
  /// - [commit]: commits the transaction.
  /// - [rollback]: rolls back the transaction.
  /// - [unbound]: makes the request dependencies with no transaction, for a route with `WorkScope.none`. It is
  ///   optional.
  /// - [retry]: the attempts for a concurrent update. The default is 3 attempts.
  PgUnitOfWork({
    required Future<Checked<Tx>> Function(R root, WorkOptions options) begin,
    required D Function(R root, Tx transaction, Work<D> work) bind,
    required Future<Checked<void>> Function(Tx transaction) commit,
    required Future<Checked<void>> Function(Tx transaction) rollback,
    D Function(R root)? unbound,
    RetryPolicy retry = const RetryPolicy(),
  }) : _work = TransactionUnitOfWork<R, D, Tx>(
         begin: begin,
         bind: bind,
         commit: commit,
         rollback: rollback,
         unbound: unbound,
         retry: retry,
       );

  final TransactionUnitOfWork<R, D, Tx> _work;

  @override
  RetryPolicy get retry => _work.retry;

  @override
  D Function(R root)? get unbound => _work.unbound;

  @override
  Future<Checked<Work<D>>> begin(R root, {required String requestId, WorkOptions options = const WorkOptions()}) =>
      _work.begin(root, requestId: requestId, options: options);

  @override
  String toString() => 'PgUnitOfWork<$R, $D, $Tx>';
}

/// The old name of [PgUnitOfWork].
@Deprecated('Use PgUnitOfWork. This name goes away in a later version.')
typedef SqlUnitOfWork<R, D, Tx> = PgUnitOfWork<R, D, Tx>;
