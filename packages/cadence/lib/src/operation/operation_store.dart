/// The store of the long-running operations.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// Keeps the long-running operations.
///
/// The engine adds a pending operation in the unit of work of the request, so that it commits with the data. The job
/// runner changes the state. Each method gives a `Fail` if the store cannot do the operation. No method throws.
abstract interface class OperationStore {
  /// Adds the [operation]. If an operation with its id exists, gives a `Fail` with `Conflict`.
  Future<Checked<void>> add(StoredOperation operation);

  /// Gives the operation [id], or `null` if the store does not have it.
  Future<Checked<StoredOperation?>> find(String id);

  /// Replaces the status of the operation `status.id`, and keeps its caller. If the store does not have it, gives a
  /// `Fail` with `NotFound`.
  Future<Checked<void>> update(OperationStatus status);
}

/// An operation as a store keeps it: the [status], and the caller that started it.
final class StoredOperation {
  /// Makes the stored operation.
  const StoredOperation(this.status, {this.subject, this.tenant});

  /// The status that a client sees.
  final OperationStatus status;

  /// The subject of the caller that started the operation, or `null` if the caller was anonymous.
  final String? subject;

  /// The tenant of the caller that started the operation, or `null`.
  final String? tenant;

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
  Future<Checked<void>> add(StoredOperation operation) async {
    if (_operations.containsKey(operation.id)) {
      return Fail(Issues.single(const Conflict(reason: 'operation_exists')));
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
    _operations[status.id] = StoredOperation(status, subject: stored.subject, tenant: stored.tenant);
    return Checked.ok;
  }

  @override
  String toString() => 'InMemoryOperationStore(${_operations.length})';
}
