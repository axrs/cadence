/// The unit of work: the transaction of one request, and the request dependencies that use it.
library;

import 'dart:async';

import 'package:cadence_contract/cadence_contract.dart';

import '../support/retry_policy.dart';
import 'rollback_actions.dart';
import 'work_options.dart';

/// The id of a unit of work. The trace and the logs show it.
///
/// The type is a view of the text, so each read of a `String` also works. A `WorkId` and the id of another kind of
/// record are different types, so a call cannot mix them.
extension type const WorkId(String value) implements String {}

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
  /// Tells that the app has no unit of work on purpose. The [reason] goes into the trace of each request.
  ///
  /// Requests then run with no transaction. Their dependencies come from `App.build(unbound:)`, or are the root. Use
  /// it for a service with no database, for example a stateless proxy. It stops the startup warning of `App.build`.
  const factory UnitOfWork.none({required String reason}) = NoUnitOfWork<R, D>;

  /// The kind of a concurrent update: `Conflict` with the reason `concurrent_update`.
  ///
  /// If the work or a store finds a concurrent update, give a `Fail` with this kind. Then the engine runs the request
  /// again. For example, a serialization failure of the database is a concurrent update.
  static const concurrentUpdate = Conflict(reason: 'concurrent_update');

  /// Begins the work of the request [requestId], and binds the request dependencies to it.
  ///
  /// The engine gives the [options] of the route, with each option from the app or from the defaults. Give the
  /// isolation, the read-only mode and the timeout to the database. If the work cannot begin, for example because
  /// the database is down, the result is a `Fail`. This method does not throw.
  Future<Checked<Work<D>>> begin(R root, {required String requestId, WorkOptions options = const WorkOptions()});

  /// How many times the engine runs a request whose work fails as a concurrent update.
  ///
  /// The work tells the engine about this failure with a `Fail` that has [concurrentUpdate].
  /// For example, a serialization failure of the database. The engine then runs the whole request again, from
  /// `begin`. If the attempts run out, the response is `409` with `Retry-After`.
  RetryPolicy get retry;

  /// Makes the request dependencies with no work, or `null` if this unit of work cannot do this.
  ///
  /// A route with no work uses this function. The stores of these dependencies can open their own transactions.
  D Function(R root)? get unbound;
}

/// The unit of work of an app that has no unit of work on purpose. Make it with `UnitOfWork.none`.
///
/// The engine does not begin a work for a request. [begin] gives a `Fail`.
final class NoUnitOfWork<R, D> implements UnitOfWork<R, D> {
  /// Makes the marker with the [reason].
  const NoUnitOfWork({required this.reason});

  /// Why the app has no unit of work, for example `stateless proxy`.
  final String reason;

  @override
  D Function(R root)? get unbound => null;

  @override
  RetryPolicy get retry => const .none();

  @override
  Future<Checked<Work<D>>> begin(
    R root, {
    required String requestId,
    WorkOptions options = const WorkOptions(),
  }) async => Fail(Issues.single(Unexpected(StateError('UnitOfWork.none does not begin a work: $reason'))));

  @override
  String toString() => 'UnitOfWork.none($reason)';
}

/// Receives each call that a [Work] refused. The engine writes the refusal to the log.
typedef WorkRefused = void Function(Work<Object?> work, IssueKind refusal);

/// The work of one request: the transaction and the request dependencies that are bound to it.
///
/// The engine calls [commit] or [rollback] one time, in the settle step. The handlers do not call them.
///
/// A bound store calls [check] before each call to the transaction. The check refuses a call on a closed work, and
/// a call from the zone of a different work.
abstract interface class Work<D> {
  /// The work of the zone of the current request, or `null` if the code does not run in the zone of a work.
  static Work<Object?>? get current => Zone.current[_workKey] as Work<Object?>?;

  /// Runs [body] in a new zone that holds the [work]. The engine runs each request with a work in this zone.
  ///
  /// If [onRefused] is not `null`, it receives each call that a work refused in the zone.
  static T runIn<T>(Work<Object?> work, T Function() body, {WorkRefused? onRefused}) =>
      runZoned(body, zoneValues: {_workKey: work, _refusedKey: onRefused});

  /// Runs [action] if the work of the current zone does not commit: after its rollback, or after a commit that failed.
  ///
  /// Use it for a change that a store keeps outside the transaction, for example the claim of an upload. The engine
  /// runs the actions of a request after the response, the last action first. A failed action goes to the log.
  ///
  /// If the code does not run in the zone of a work, the result is `false`, and the engine does not keep [action].
  static bool onRollback(RollbackAction action) {
    final work = current;
    if (work == null) return false;
    addRollbackAction(work, action);
    return true;
  }

  /// Does the [check] of the [work]. Use it to write the `check` method of a new type of work.
  ///
  /// If the current zone holds a different work, the result is a `Fail` with `WorkMismatch`. Else, if the work is
  /// not [WorkState.open], the result is a `Fail` with `WorkClosed`. Each `Fail` also goes to the `onRefused`
  /// function of the zone.
  static Checked<void> checkFor(Work<Object?> work) {
    final IssueKind? refusal = switch (current) {
      final other? when !identical(other, work) => const WorkMismatch(),
      _ when work.state != .open => const WorkClosed(),
      _ => null,
    };
    if (refusal == null) return .ok;
    (Zone.current[_refusedKey] as WorkRefused?)?.call(work, refusal);
    return Fail(Issues.single(refusal));
  }

  /// The id of the work. The trace and the logs show it.
  WorkId get id;

  /// The state of the work.
  WorkState get state;

  /// The request dependencies. Their stores use the transaction of this work.
  D get deps;

  /// Makes the changes of the work permanent, and closes the work.
  ///
  /// If the work is not [WorkState.open], the result is a `Fail` with `WorkClosed`.
  Future<Checked<void>> commit();

  /// Discards the changes of the work, and closes the work.
  ///
  /// If the work is not [WorkState.open], the result is a `Fail` with `WorkClosed`.
  Future<Checked<void>> rollback();

  /// Checks that a store can use this work now. A bound store calls it before each call to the transaction.
  ///
  /// The result is a `Fail` with `WorkMismatch` if the call comes from the request of a different work. Else, the
  /// result is a `Fail` with `WorkClosed` if the work is not open. This method does not throw.
  Checked<void> check();
}

/// The key of the work in the zone of a request.
const _workKey = #cadence.work;

/// The key of the [WorkRefused] function in the zone of a request.
const _refusedKey = #cadence.work.refused;

/// A [UnitOfWork] for a store that has one transaction object of the type [T].
///
/// ```dart
/// final work = TransactionUnitOfWork<ShopRoot, ShopDeps, PgTx>(
///   begin: (root, options) => root.pool.begin(isolation: options.isolation, readOnly: options.readOnly),
///   bind: (root, tx, work) => ShopDeps.bound(root, tx, work),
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
  /// - [begin]: begins a transaction with the options of the work.
  /// - [bind]: makes the request dependencies, with stores that use the transaction. Give the work to each store.
  ///   The store calls `work.check()` before each call. Do not read `work.dependencies` in [bind]. If [bind]
  ///   throws, `begin` rolls back the transaction and gives a `Fail` with `Unexpected`.
  /// - [commit]: commits the transaction.
  /// - [rollback]: rolls back the transaction.
  /// - [unbound]: makes the request dependencies with no transaction. It is optional.
  /// - [retry]: the attempts for a concurrent update. The default is 3 attempts.
  ///
  /// If a function finds a serialization failure, it must give a `Fail` with
  /// [UnitOfWork.concurrentUpdate]. Then the engine runs the request again.
  const TransactionUnitOfWork({
    required Future<Checked<T>> Function(R root, WorkOptions options) begin,
    required D Function(R root, T transaction, Work<D> work) bind,
    required Future<Checked<void>> Function(T transaction) commit,
    required Future<Checked<void>> Function(T transaction) rollback,
    this.unbound,
    this.retry = const RetryPolicy(),
  }) : _begin = begin,
       _bind = bind,
       _commit = commit,
       _rollback = rollback;

  final Future<Checked<T>> Function(R root, WorkOptions options) _begin;
  final D Function(R root, T transaction, Work<D> work) _bind;
  final Future<Checked<void>> Function(T transaction) _commit;
  final Future<Checked<void>> Function(T transaction) _rollback;

  @override
  final D Function(R root)? unbound;

  @override
  final RetryPolicy retry;

  @override
  Future<Checked<Work<D>>> begin(
    R root, {
    required String requestId,
    WorkOptions options = const WorkOptions(),
  }) async {
    switch (await _begin(root, options)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: final transaction):
        final work = _TransactionWork<D, T>(WorkId(requestId), transaction, commit: _commit, rollback: _rollback);
        try {
          work.deps = _bind(root, transaction, work);
        } on Object catch (error, stackTrace) {
          // Close the open transaction. Else it stays open, and on SQLite it stops each write after it.
          try {
            await _rollback(transaction);
          } on Object {
            // Give the error of `bind`. It is the cause.
          }
          return Fail(Issues.single(Unexpected(error, stackTrace)));
        }
        return Pass(work);
    }
  }
}

final class _TransactionWork<D, T> implements Work<D> {
  _TransactionWork(
    this.id,
    T transaction, {
    required Future<Checked<void>> Function(T transaction) commit,
    required Future<Checked<void>> Function(T transaction) rollback,
  }) : _transaction = transaction,
       _commit = commit,
       _rollback = rollback;

  @override
  final WorkId id;

  // The `bind` function makes the dependencies after the work. Thus the field is late.
  @override
  late final D deps;

  final T _transaction;
  final Future<Checked<void>> Function(T transaction) _commit;
  final Future<Checked<void>> Function(T transaction) _rollback;

  @override
  WorkState state = .open;

  @override
  Future<Checked<void>> commit() => _settle(_commit);

  @override
  Future<Checked<void>> rollback() => _settle(_rollback);

  @override
  Checked<void> check() => Work.checkFor(this);

  Future<Checked<void>> _settle(Future<Checked<void>> Function(T transaction) step) async {
    if (state != .open) return Fail(Issues.single(const WorkClosed()));
    state = .settling;
    try {
      return await step(_transaction);
    } finally {
      // Close the work also if the step fails or throws. Do not use the transaction again.
      state = .closed;
    }
  }

  @override
  String toString() => 'Work($id, ${state.name})';
}
