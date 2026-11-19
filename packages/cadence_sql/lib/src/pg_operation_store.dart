/// The long-running operations in a Postgres table.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:postgres/postgres.dart';

import 'pg_pool.dart';

/// An [OperationStore] on the table `cadence_operations`, in the transaction of a work.
///
/// The engine adds a pending operation in the transaction of the request, so it commits with the data. The job
/// runner changes the state in the transaction of the job. Delete the old operations with [purge] in a scheduled job.
///
/// Make the table with the file `lib/sql/postgres/cadence_operations.sql` of this package. Copy the file into the
/// migrations of your service, and apply it with your migration tool, for example Flyway.
final class PgOperationStore implements OperationStore {
  /// Makes the store on the transaction [tx] of a work.
  ///
  /// If you give [work], the store calls `work.check()` before each change.
  const PgOperationStore(this.tx, {Work<Object?>? work}) : _work = work;

  /// The transaction of the work.
  final PgTx tx;

  final Work<Object?>? _work;

  static final _add = Sql.named('''
INSERT INTO cadence_operations
  (id, name, state, subject, tenant, issuer, created_at, updated_at, progress, message, location, problem)
VALUES (@id, @name, @state, @subject, @tenant, @issuer, @createdAt, @updatedAt, @progress, @message, @location,
  @problem:jsonb)
ON CONFLICT (id) DO NOTHING
RETURNING 1''');

  static final _find = Sql.named('''
SELECT id, name, state, subject, tenant, issuer, created_at, updated_at, progress, message, location, problem
FROM cadence_operations WHERE id = @id''');

  static final _update = Sql.named('''
UPDATE cadence_operations
SET state = @state, updated_at = @updatedAt, progress = @progress, message = @message, location = @location,
    problem = @problem:jsonb
WHERE id = @id AND state NOT IN ('succeeded', 'failed', 'cancelled')
RETURNING 1''');

  static final _purge = Sql.named('''
DELETE FROM cadence_operations
WHERE state IN ('succeeded', 'failed', 'cancelled') AND updated_at < @before''');

  @override
  Future<Checked<void>> add(StoredOperation operation) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final added = await tx.execute(
      _add,
      parameters: {
        ..._valuesOf(operation.status),
        'name': operation.status.name,
        'subject': operation.subject,
        'tenant': operation.tenant,
        'issuer': operation.issuer,
        'createdAt': operation.status.createdAt.toUtc(),
      },
    );
    return added.andThen(
      (rows) => rows.isEmpty ? Fail(Issues.single(const Conflict(reason: 'operation_exists'))) : Checked.ok,
    );
  }

  @override
  Future<Checked<StoredOperation?>> find(String id) async => (await tx.execute(_find, parameters: {'id': id})).map(
    (rows) => switch (rows.firstOrNull) {
      null => null,
      final row => _operationOf(row),
    },
  );

  @override
  Future<Checked<void>> update(OperationStatus status) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    switch (await tx.execute(_update, parameters: _valuesOf(status))) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value) when value.isNotEmpty:
        return Checked.ok;
      case Pass():
        // No row changed. Either the operation is not there, or its state is finished.
        return (await find(status.id)).andThen(
          (found) => Fail(
            Issues.single(
              found == null ? NotFound('operation', status.id) : const Conflict(reason: 'operation_finished'),
            ),
          ),
        );
    }
  }

  @override
  Future<Checked<int>> purge(DateTime before) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final deleted = await tx.execute(_purge, parameters: {'before': before.toUtc()});
    return deleted.map((result) => result.affectedRows);
  }

  /// The values of the [status] that `update` changes.
  static Map<String, Object?> _valuesOf(OperationStatus status) => {
    'id': status.id,
    'state': status.state.name,
    'updatedAt': status.updatedAt.toUtc(),
    'progress': status.progress,
    'message': status.message,
    'location': status.location?.toString(),
    'problem': switch (status.problem) {
      final problem? => OperationStatus.problemOf(problem),
      null => null,
    },
  };

  /// Makes the operation from a [row] of `_find`.
  static StoredOperation _operationOf(ResultRow row) {
    final [id, name, state, subject, tenant, issuer, createdAt, updatedAt, progress, message, location, problem] = row;
    return StoredOperation(
      OperationStatus(
        id: id! as String,
        name: name! as String,
        state: OperationState.values.byName(state! as String),
        createdAt: (createdAt! as DateTime).toUtc(),
        updatedAt: (updatedAt! as DateTime).toUtc(),
        progress: progress as double?,
        message: message as String?,
        location: switch (location) {
          final String text => Uri.parse(text),
          _ => null,
        },
        problem: problem as Map<String, Object?>?,
      ),
      subject: subject as String?,
      tenant: tenant as String?,
      issuer: issuer as String?,
    );
  }

  @override
  String toString() => 'PgOperationStore';
}
