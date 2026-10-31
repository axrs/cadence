/// The wait of a client for a long-running operation.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:treble/treble.dart' as treble;

import 'cadence_client.dart';
import 'client_retry.dart';
import 'endpoint_client.dart';
import 'endpoint_response.dart';

/// Waits for long-running operations.
extension OperationWait on CadenceClient {
  /// Reads the status of the operation [started] again, until its state is finished, and gives the last status.
  ///
  /// Give the status of the `202` that started the operation. The client waits [backoff] before each read, and the
  /// time of `Retry-After` if the server gives a longer time. [pause] does the wait. A test can give a [pause] that
  /// does not wait.
  ///
  /// The result is one of these:
  ///
  /// * `Ok` with the finished status: `succeeded`, `failed` or `cancelled`.
  /// * `Err` with [OperationProblem] if the server gives a problem, for example `404` for an other caller.
  /// * `Err` with `TimeoutFailure` if the total of the waits is more than [timeout].
  /// * `Err` with the failure of a read.
  ///
  /// This method does not throw.
  Future<treble.Result<OperationStatus>> waitFor(
    OperationStatus started, {
    Backoff backoff = const Backoff.exponential(first: Duration(seconds: 1), max: Duration(seconds: 30)),
    Duration timeout = const Duration(minutes: 10),
    Future<void> Function(Duration wait)? pause,
  }) async {
    final waitFor = pause ?? (wait) => Future<void>.delayed(wait);
    var status = started;
    var waited = Duration.zero;
    Duration? retryAfter;
    for (var attempt = 1; !status.state.finished; attempt++) {
      final delay = backoff.after(attempt);
      final wait = retryAfter != null && retryAfter > delay ? retryAfter : delay;
      waited += wait;
      if (waited > timeout) {
        return treble.Err(treble.TimeoutFailure('The operation ${status.id} did not finish in $timeout.'));
      }
      await waitFor(wait);
      switch (await OperationEndpoints.get(this, status.id)) {
        case treble.Err(:final failure):
          return treble.Err(failure);
        case treble.Ok(value: Answered(body: final OperationStatus read, :final meta)):
          status = read;
          retryAfter = meta.retryAfter;
        case treble.Ok(value: final ProblemResponse problem):
          return treble.Err(
            OperationProblem('The server gave a problem for the operation ${status.id}.', response: problem),
          );
        case treble.Ok(value: final other):
          return treble.Err(
            UnexpectedResponse(
              'The status of an operation has no body.',
              endpoint: 'GetOperation',
              status: other.status,
            ),
          );
      }
    }
    return treble.Ok(status);
  }
}

/// The server answered the status resource of an operation with a problem, for example `404`.
final class OperationProblem extends treble.HttpFailure {
  /// Makes the failure with the [response] of the server.
  const OperationProblem(super.message, {required this.response});

  /// The problem of the server.
  final ProblemResponse response;

  @override
  String toString() => 'OperationProblem(${response.status}: $message)';
}
