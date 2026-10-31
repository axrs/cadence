/// The routes of the status resource of the long-running operations.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../handler/api_handler.dart';
import '../handler/request_context.dart';
import '../reply/payload.dart';
import '../reply/reply.dart';
import '../route/route.dart';
import '../support/clock.dart';
import 'operation_store.dart';

/// The status resource of the long-running operations: the routes of `OperationEndpoints`.
///
/// ```dart
/// final operations = Operations<ShopDeps>(store: (deps) => deps.operations, cancellable: true);
/// App.build(routes: [...shopRoutes, ...operations.routes], operations: (deps) => deps.operations, …);
/// ```
///
/// Only the caller that started an operation can read it: an other subject or tenant gets `404`. A finished
/// operation is visible for the time [retention] after its last change. Call `OperationStore.purge` in a scheduled
/// job to remove the old operations from the store.
final class Operations<D> {
  /// Makes the routes with the [store] of the dependencies.
  ///
  /// If [cancellable] is `true`, the routes have `DELETE /operations/:operationId`.
  const Operations({
    required OperationStore Function(D dependencies) store,
    this.retention = const Duration(days: 7),
    this.cancellable = false,
    this.clock = const Clock.system(),
  }) : storeBuilder = store;

  /// Gives the store of the operations from the dependencies of a request.
  final OperationStore Function(D dependencies) storeBuilder;

  /// How long a finished operation stays visible.
  final Duration retention;

  /// Whether a caller can cancel an operation that is not finished.
  final bool cancellable;

  /// The clock that gives the age of a finished operation.
  final Clock clock;

  /// The routes: `GET /operations/:operationId`, and `DELETE` if [cancellable] is `true`.
  List<Route<Object?, D>> get routes => [
    Route<String, D>.of(OperationEndpoints.get, (dependencies) => _GetHandler(this, storeBuilder(dependencies))),
    if (cancellable)
      Route<String, D>.of(
        OperationEndpoints.cancel,
        (dependencies) => _CancelHandler(this, storeBuilder(dependencies)),
      ),
  ];

  /// Gives the operation [id] if the caller of [ctx] started it, and it is visible. Else gives `NotFound`.
  Future<Checked<StoredOperation>> owned(OperationStore operations, String id, RequestContext ctx) async {
    final StoredOperation? found;
    switch (await operations.find(id)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        found = value;
    }
    final identity = ctx.identity;
    final visible =
        found != null &&
        found.subject == identity?.subject &&
        found.tenant == identity?.tenant &&
        (!found.status.state.finished || clock.now().isBefore(found.status.updatedAt.add(retention)));
    if (!visible) return Fail(Issues.single(NotFound('operation', id)));
    return Pass(found);
  }

  @override
  String toString() => 'Operations(retention: $retention, cancellable: $cancellable)';
}

/// Gives the status of an operation.
final class _GetHandler<D> extends ActionHandler<String> {
  const _GetHandler(this.operations, this.store);

  final Operations<D> operations;
  final OperationStore store;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (await operations.owned(
    store,
    incoming,
    ctx,
  )) {
    Pass(:final value) => Reply.ok(OperationStatus.contract.of(value.status)),
    Fail(:final issues) => Reply.reject(issues),
  };

  @override
  String toString() => '_GetHandler';
}

/// Cancels an operation that is not finished.
final class _CancelHandler<D> extends ActionHandler<String> {
  const _CancelHandler(this.operations, this.store);

  final Operations<D> operations;
  final OperationStore store;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    final StoredOperation found;
    switch (await operations.owned(store, incoming, ctx)) {
      case Fail(:final issues):
        return Reply.reject(issues);
      case Pass(:final value):
        found = value;
    }
    if (found.status.state.finished) return Reply.fail(const Conflict(reason: 'operation_finished'));
    final cancelled = found.status.to(.cancelled, operations.clock.now(), note: 'cancelled by the caller');
    return switch (await store.update(cancelled)) {
      Pass() => Reply.ok(OperationStatus.contract.of(cancelled)),
      Fail(:final issues) => Reply.reject(issues),
    };
  }

  @override
  String toString() => '_CancelHandler';
}
