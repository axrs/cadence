part of 'job_runner.dart';

/// The status of the operation of a job, while the runner runs the job.
final class _Operation {
  _Operation(this.status);

  OperationStatus status;

  /// The state of the writes of the progress: no progress waits, a progress waits, or the caller cancelled.
  _Writer writer = const _Idle();

  /// The write of the progress that runs, or `null`.
  Future<void>? writing;

  /// Whether the runner found that the caller cancelled the operation.
  bool get cancelled => writer is _Cancelled;

  @override
  String toString() => '_Operation($status)';
}

/// The state of the writes of the progress of an [_Operation].
sealed class _Writer {
  const _Writer();
}

/// No progress waits for its write.
final class _Idle extends _Writer {
  const _Idle();
}

/// The progress [next] waits for its write.
final class _Pending extends _Writer {
  const _Pending(this.next);

  final OperationStatus next;
}

/// The caller cancelled the operation. The runner writes no more progress.
final class _Cancelled extends _Writer {
  const _Cancelled();
}

/// The steps of [JobRunner] that write the progress and the end of a long-running operation.
extension _OperationProgress<R, D> on JobRunner<R, D> {
  /// Gives the function that records the progress of the [operation] of the job [jobId], or `null` if there is no
  /// operation.
  ///
  /// The function does not wait for the write. One write runs at a time, and it writes the last progress. Thus the
  /// work of the attempt can hold the only write connection of the store, and the job does not stop.
  Future<void> Function(double fraction, String? message)? _progressOf(String jobId, _Operation? operation) =>
      operation == null
      ? null
      : (fraction, message) async {
          if (operation.cancelled) return;
          final status = operation.status.to(.running, clock.now(), fraction: fraction, note: message);
          operation.status = status;
          operation.writer = _Pending(status);
          operation.writing ??= _writeProgress(jobId, operation);
        };

  /// Writes the last progress of the [operation] in a new work, until no progress waits.
  ///
  /// The store can keep a finished state, for example a cancel of the caller. Then the operation is `cancelled` for
  /// the handler, and the runner writes no more progress. A failure of the store does not stop the job.
  Future<void> _writeProgress(String jobId, _Operation operation) async {
    for (var writer = operation.writer; writer is _Pending; writer = operation.writer) {
      operation.writer = const _Idle();
      final next = writer.next;
      final written = await _inWorkWith(jobId, (deps) => operationsBuilder!(deps).update(next));
      if (written case Fail(:final issues)) {
        if (_finishedIn(issues)) {
          operation.writer = const _Cancelled();
        } else {
          logger.warn(
            'The runner did not write the progress of an operation.',
            fields: {'jobId': jobId, 'issues': logger.redaction.codes(issues)},
          );
        }
      }
    }
    operation.writing = null;
  }

  /// If the job [jobId] runs an operation that is not finished, writes the state `running`, and gives the operation.
  /// If the operation is finished, for example cancelled, gives it with no change. If the job runs no operation,
  /// gives `null`. A failure of the store does not stop the job, so it gives `null`.
  Future<_Operation?> _startOperation(String jobId) async {
    final make = operationsBuilder;
    if (make == null) return null;
    final found = await _inWorkWith(jobId, (deps) async {
      final operationStore = make(deps);
      switch (await operationStore.find(jobId)) {
        case Fail(:final issues):
          return Fail<OperationStatus?>(issues);
        case Pass(value: null):
          return const Pass<OperationStatus?>(null);
        case Pass(value: final stored?):
          if (stored.status.isFinished) return Pass<OperationStatus?>(stored.status);
          final running = stored.status.to(.running, clock.now());
          return (await operationStore.update(running)).map((_) => running);
      }
    });
    if (found case Pass(value: final status?)) return _Operation(status);
    return null;
  }

  /// Writes the final state of the [operation] after the [decision], in the work of [deps].
  ///
  /// A job that runs again keeps the state `running`. A dead letter gives `failed` with the problem of its issues.
  /// If the caller cancelled the operation while the job ran, the operation stays `cancelled`.
  Future<Checked<void>> _finishOperation(
    D deps,
    _Operation? operation,
    JobDecision decision, {
    JobOutcome? outcome,
  }) async {
    if (operation == null) return Checked.ok;
    final next = _nextStatus(clock.now(), operation.status, decision, outcome: outcome);
    if (next == null) return Checked.ok;
    // The store keeps a finished state, for example a cancel of the caller. Then the state does not change.
    final updated = await operationsBuilder!(deps).update(next);
    if (updated case Fail(:final issues) when _finishedIn(issues)) return Checked.ok;
    if (updated is Pass) operation.status = next;
    return updated;
  }

  /// Writes the final state of the [operation] after the attempt [result], in a new work. A failure goes to the log.
  Future<void> _writeFinal(_Operation operation, JobAttempt result) async {
    await operation.writing;
    final jobId = result.job.jobId;
    final finished = await _inWorkWith(
      jobId,
      (deps) => _finishOperation(deps, operation, decide(result), outcome: result.outcome),
    );
    if (finished case Fail(:final issues)) {
      logger.error(
        'The runner did not write the state of an operation.',
        fields: {'jobId': jobId, 'issues': logger.redaction.codes(issues)},
      );
    }
  }
}

/// Whether the [issues] say that the stored operation is finished.
bool _finishedIn(Issues issues) => issues.any((issue) => issue.kind == OperationStore.operationFinished);

/// Gives the final state of an operation with the [status] after the [decision], at [now]. Gives `null` if the
/// job runs again.
OperationStatus? _nextStatus(
  DateTime now,
  OperationStatus status,
  JobDecision decision, {
  JobOutcome? outcome,
}) => switch (decision.next) {
  .done => status.to(.succeeded, now, fraction: 1, resultAt: outcome is JobDone ? outcome.location : null),
  .cancelled => status.to(.cancelled, now, note: decision.note),
  .dead => status.to(.failed, now, failure: Problem.toData(decision.issues!)),
  .requeued || .retried => null,
};
