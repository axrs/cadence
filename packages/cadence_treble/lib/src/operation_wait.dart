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
  /// * `Err` with [OperationProblem] if the server gives a problem, for example `404` for another caller.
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
      final wait = _later(backoff.after(attempt), retryAfter);
      waited += wait;
      if (waited > timeout) return _timedOut(status.id, timeout);
      await waitFor(wait);
      switch (await _poll(status.id)) {
        case treble.Err(:final failure):
          return treble.Err(failure);
        case treble.Ok(value: (final read, final after)):
          status = read;
          retryAfter = after;
      }
    }
    return treble.Ok(status);
  }

  /// Gives the [retryAfter] time of the server if it is longer than the [delay] of the backoff. Else gives [delay].
  static Duration _later(Duration delay, Duration? retryAfter) =>
      retryAfter != null && retryAfter > delay ? retryAfter : delay;

  /// Gives the failure of an operation [id] that did not finish in the [timeout].
  static treble.Result<OperationStatus> _timedOut(String id, Duration timeout) =>
      treble.Err(treble.TimeoutFailure('The operation $id did not finish in $timeout.'));

  /// Reads the status of the operation [id], and the time that the server asks the client to wait.
  Future<treble.Result<(OperationStatus, Duration?)>> _poll(String id) async =>
      switch (await OperationEndpoints.get(this, id)) {
        treble.Err(:final failure) => treble.Err(failure),
        treble.Ok(value: Answered(body: final OperationStatus read, :final meta)) => treble.Ok((read, meta.retryAfter)),
        treble.Ok(value: final ProblemResponse problem) => treble.Err(
          OperationProblem('The server gave a problem for the operation $id.', response: problem),
        ),
        treble.Ok(value: final other) => treble.Err(
          UnexpectedResponse('The status of an operation has no body.', endpoint: 'GetOperation', status: other.status),
        ),
      };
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
