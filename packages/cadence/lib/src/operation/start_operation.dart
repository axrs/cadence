/// Starts a long-running operation from a handler.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../effect/effects.dart';
import '../job/enqueue_job.dart';
import '../job/job.dart';

/// Starts long-running operations as effects.
extension StartOperation on Effects {
  /// Starts an operation that the [job] runs with the [input], and gives its pending status.
  ///
  /// The operation is an `EnqueueJob` effect. Thus the job starts only after the commit, and if the request rolls
  /// back, the operation does not exist. The engine adds the pending operation to the `OperationStore` of
  /// `App.build(operations:)` in the unit of work of the request. The id of the operation is the id of the job.
  ///
  /// ```dart
  /// final operation = ctx.effects.startOperation(exportOrders, IncomingExport(month: month));
  /// return Reply.operation(operation);
  /// ```
  OperationStatus startOperation<I>(Job<I, Object?> job, I input) {
    final recorded = record(EnqueueJob.of(job, input, operation: true));
    return OperationStatus.pending(recorded.effectId, job.name, recorded.recordedAt);
  }
}
