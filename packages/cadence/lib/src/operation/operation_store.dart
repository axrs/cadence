/// The store of the long-running operations.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// Keeps the long-running operations.
///
/// The engine adds a pending operation in the unit of work of the request, so that it commits with the data. The job
/// runner changes the state. Each method gives a `Fail` if the store cannot do the operation. No method throws.
abstract interface class OperationStore {
  /// The kind of an operation that exists: `Conflict` with the reason `operation_exists`. [create] gives it.
  static const operationExists = Conflict(reason: 'operation_exists');

  /// The kind of a finished operation: `Conflict` with the reason `operation_finished`. [update] gives it.
  static const operationFinished = Conflict(reason: 'operation_finished');

  /// Adds the new [operation]. If an operation with its id exists, gives a `Fail` with [operationExists].
  Future<Checked<void>> create(StoredOperation operation);

  /// Gives the operation [id], or `null` if the store does not have it.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<StoredOperation?>> find(String id);

  /// Replaces the status of the operation `status.id`, and keeps its caller. If the store does not have it, gives a
  /// `Fail` with `NotFound`.
  ///
  /// A finished state does not change. If the stored state is finished, the store keeps it and gives a `Fail` with
  /// [operationFinished]. The store does the check and the change in one step.
  /// Thus a late progress of a job cannot replace a cancel, and a cancel cannot replace the result of a job.
  Future<Checked<void>> update(OperationStatus status);

  /// Removes each finished operation whose last change is before [before], and gives the number of operations that
  /// it removed. Call it in a scheduled job.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<int>> purge({required DateTime before});
}

/// An operation as a store keeps it: the [status], and the caller that started it.
final class StoredOperation {
  /// Makes the stored operation.
  const StoredOperation(this.status, {this.subject, this.tenant, this.issuer});

  /// The status that a client sees.
  final OperationStatus status;

  /// The subject of the caller that started the operation, or `null` if the caller was anonymous.
  final String? subject;

  /// The tenant of the caller that started the operation, or `null`.
  final String? tenant;

  /// The issuer of the caller that started the operation, or `null` if the caller was anonymous.
  ///
  /// Two issuers can give the same subject. Thus the owner of the operation is the issuer and the subject together.
  final String? issuer;

  /// The id of the operation.
  String get id => status.id;

  @override
  String toString() => 'StoredOperation(${status.id}, ${status.state.name})';
}

/// An [OperationStore] in memory, for one process and for tests.
final class InMemoryOperationStore implements OperationStore {
  final Map<String, StoredOperation> _operations = {};

  /// The operations, by their id.
  Map<String, StoredOperation> get operations => .unmodifiable(_operations);

  @override
  Future<Checked<void>> create(StoredOperation operation) async {
    if (_operations.containsKey(operation.id)) {
      return Fail(Issues.single(OperationStore.operationExists));
    }
    _operations[operation.id] = operation;
    return Checked.ok;
  }

  @override
  Future<Checked<StoredOperation?>> find(String id) async => Pass(_operations[id]);

  @override
  Future<Checked<void>> update(OperationStatus status) async {
    final stored = _operations[status.id];
    if (stored == null) return Fail(Issues.single(const NotFound('operation')));
    if (stored.status.isFinished) return Fail(Issues.single(OperationStore.operationFinished));
    _operations[status.id] = StoredOperation(
      status,
      subject: stored.subject,
      tenant: stored.tenant,
      issuer: stored.issuer,
    );
    return Checked.ok;
  }

  @override
  Future<Checked<int>> purge({required DateTime before}) async {
    final old = [
      for (final MapEntry(:key, :value) in _operations.entries)
        if (value.status.isFinished && value.status.updatedAt.isBefore(before)) key,
    ];
    old.forEach(_operations.remove);
    return Pass(old.length);
  }

  @override
  String toString() => 'InMemoryOperationStore(${_operations.length})';
}
