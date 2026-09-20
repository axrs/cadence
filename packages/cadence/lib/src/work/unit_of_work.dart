/// The unit of work: the transaction of one request, and the request dependencies that use it.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// The state of a [Work]. A work goes from [open] to [settling] to [closed], and does not go back.
enum WorkState {
  /// The work accepts calls. The stores of the request can use it.
  open,

  /// The work does its `commit` or its `rollback` now.
  settling,

  /// The work did its `commit` or its `rollback`. It does not accept calls.
  closed,
}

/// Begins one [Work] for each request, and makes the request dependencies [D] from the root dependencies [R].
///
/// The root [R] lives for the process. It has the connection pool, the clients and the configuration. The request
/// dependencies [D] live for one request. Their stores use the transaction of the work.
///
/// cadence does not know the database. The app gives each function. Use [TransactionUnitOfWork] for a store that
/// has one transaction object.
abstract interface class UnitOfWork<R, D> {
  /// Begins the work of the request [requestId], and binds the request dependencies to it.
  ///
  /// If the work cannot begin, for example because the database is down, the result is a `Fail`. This method does
  /// not throw.
  Future<Checked<Work<D>>> begin(R root, {required String requestId});

  /// Makes the request dependencies with no work, or `null` if this unit of work cannot do this.
  ///
  /// A route with no work uses this function. The stores of these dependencies can open their own transactions.
  D Function(R root)? get unbound;
}

/// The work of one request: the transaction and the request dependencies that are bound to it.
///
/// The engine calls [commit] or [rollback] one time, in the settle step. The handlers do not call them.
abstract interface class Work<D> {
  /// The id of the work. The trace and the logs show it.
  String get id;

  /// The state of the work.
  WorkState get state;

  /// The request dependencies. Their stores use the transaction of this work.
  D get dependencies;

  /// Makes the changes of the work permanent, and closes the work.
  ///
  /// If the work is not [WorkState.open], the result is a `Fail` with `WorkClosed`.
  Future<Checked<void>> commit();

  /// Discards the changes of the work, and closes the work.
  ///
  /// If the work is not [WorkState.open], the result is a `Fail` with `WorkClosed`.
  Future<Checked<void>> rollback();
}

/// A [UnitOfWork] for a store that has one transaction object of the type [T].
///
/// ```dart
/// final work = TransactionUnitOfWork<ShopRoot, ShopDeps, PgTx>(
///   begin: (root) => root.pool.begin(),
///   bind: (root, tx) => ShopDeps.bound(root, tx),
///   commit: (tx) => tx.commit(),
///   rollback: (tx) => tx.rollback(),
///   unbound: ShopDeps.unbound,
/// );
/// ```
///
/// The functions must return a `Fail` for a failure. If a function throws, the safety net of the engine catches the
/// error. The work then closes.
final class TransactionUnitOfWork<R, D, T> implements UnitOfWork<R, D> {
  /// Makes a unit of work from the functions of the app.
  ///
  /// - [begin]: begins a transaction.
  /// - [bind]: makes the request dependencies, with stores that use the transaction.
  /// - [commit]: commits the transaction.
  /// - [rollback]: rolls back the transaction.
  /// - [unbound]: makes the request dependencies with no transaction. It is optional.
  const TransactionUnitOfWork({
    required Future<Checked<T>> Function(R root) begin,
    required D Function(R root, T transaction) bind,
    required Future<Checked<void>> Function(T transaction) commit,
    required Future<Checked<void>> Function(T transaction) rollback,
    this.unbound,
  }) : _begin = begin,
       _bind = bind,
       _commit = commit,
       _rollback = rollback;

  final Future<Checked<T>> Function(R root) _begin;
  final D Function(R root, T transaction) _bind;
  final Future<Checked<void>> Function(T transaction) _commit;
  final Future<Checked<void>> Function(T transaction) _rollback;

  @override
  final D Function(R root)? unbound;

  @override
  Future<Checked<Work<D>>> begin(R root, {required String requestId}) async => switch (await _begin(root)) {
    Fail(:final issues) => Fail(issues),
    Pass(value: final transaction) => Pass(
      _TransactionWork<D, T>(requestId, _bind(root, transaction), transaction, _commit, _rollback),
    ),
  };
}

final class _TransactionWork<D, T> implements Work<D> {
  _TransactionWork(this.id, this.dependencies, this._transaction, this._commit, this._rollback);

  @override
  final String id;

  @override
  final D dependencies;

  final T _transaction;
  final Future<Checked<void>> Function(T transaction) _commit;
  final Future<Checked<void>> Function(T transaction) _rollback;

  @override
  WorkState state = WorkState.open;

  @override
  Future<Checked<void>> commit() => _settle(_commit);

  @override
  Future<Checked<void>> rollback() => _settle(_rollback);

  Future<Checked<void>> _settle(Future<Checked<void>> Function(T transaction) step) async {
    if (state != WorkState.open) return Fail(Issues.single(const WorkClosed()));
    state = WorkState.settling;
    try {
      return await step(_transaction);
    } finally {
      // Close the work also if the step fails or throws. Do not use the transaction again.
      state = WorkState.closed;
    }
  }

  @override
  String toString() => 'Work($id, ${state.name})';
}
