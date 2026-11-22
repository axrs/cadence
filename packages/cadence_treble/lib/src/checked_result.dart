/// The conversion of treble results to cadence `Checked` values.
library;

import 'package:cadence/cadence.dart' show retryAfterOf;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:treble/treble.dart' as treble;

/// Gives the issue kind for a treble [failure] in a call to the [service].
///
/// The [contract] is the name of the contract of the response. If you do not give it, the name of the [service]
/// applies. The mapping is:
///
/// | treble failure | issue kind | status |
/// |---|---|---|
/// | `TimeoutFailure` | `UpstreamTimedOut` | 504 |
/// | `CancelledFailure` | `DeadlineExceeded` | 504 |
/// | `ConnectionFailure`, `InsecureRequestFailure` | `UpstreamFailed` | 502 |
/// | `StatusFailure` with `429` or `503` | `UpstreamUnavailable` with the wait of `Retry-After` | 503 |
/// | Another `StatusFailure` | `UpstreamFailed` with the status of the service | 502 |
/// | `DecodeFailure` | `ContractViolation` with `Direction.upstream` | 502 |
/// | each other failure | `Unexpected` | 500 |
///
/// The [failure] is the cause of `UpstreamFailed` and the error of `Unexpected`. It is not in the params, because
/// it can contain secrets.
IssueKind issueKindOf(treble.HttpFailure failure, {required String service, String? contract}) => switch (failure) {
  treble.TimeoutFailure() => UpstreamTimedOut(service),
  treble.CancelledFailure() => const DeadlineExceeded(),
  treble.ConnectionFailure() || treble.InsecureRequestFailure() => UpstreamFailed(service, cause: failure),
  treble.StatusFailure(status: 429 || 503, :final response) => UpstreamUnavailable(
    service,
    retryAfter: retryAfterOf(response.headers.first('retry-after')),
  ),
  treble.StatusFailure(:final status) => UpstreamFailed(service, cause: failure, upstreamStatus: status),
  treble.DecodeFailure() => ContractViolation(contract ?? service, direction: .upstream),
  _ => Unexpected(failure),
};

/// Converts a treble `Result` to a cadence `Checked`.
extension ResultToChecked<T> on treble.Result<T> {
  /// Gives `Pass` with the value of `Ok`, or `Fail` with one issue for the failure of `Err`.
  ///
  /// See [issueKindOf] for the issue of each failure.
  Checked<T> checked({required String service, String? contract}) => switch (this) {
    treble.Ok(:final value) => Pass(value),
    treble.Err(:final failure) => Fail(Issues.single(issueKindOf(failure, service: service, contract: contract))),
  };
}

/// Converts the treble `Result` of an outbound call to a cadence `Checked`.
///
/// ```dart
/// final product = await api
///     .get('/products/$id')
///     .andThen((response) => response.json.decode(readProduct))
///     .checked(service: 'catalog');
/// ```
extension CheckedFromResult<T> on Future<treble.Result<T>> {
  /// Gives `Pass` with the value of `Ok`, or `Fail` with one issue for the failure of `Err`.
  ///
  /// See [issueKindOf] for the issue of each failure. treble does not throw. If the future throws all the same, the
  /// result is `Fail` with `Unexpected`. This method does not throw.
  Future<Checked<T>> checked({required String service, String? contract}) async {
    try {
      return (await this).checked(service: service, contract: contract);
    } on Object catch (error, stackTrace) {
      return Fail(Issues.single(Unexpected(error, stackTrace)));
    }
  }
}
