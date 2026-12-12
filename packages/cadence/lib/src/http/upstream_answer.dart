/// The issue of an answer of another system, for each HTTP client.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../support/clock.dart';
import 'http_date.dart';
import 'status_class.dart';

/// Checks the status of an answer of another system.
///
/// The app brings its own HTTP client. Give the status and the `Retry-After` header of the answer:
///
/// ```dart
/// final checked = UpstreamAnswer.check('rates', response.statusCode, retryAfter: response.headers['retry-after']);
/// ```
abstract final class UpstreamAnswer {
  /// Gives `Pass` with the [status] of an answer of the [service], or `Fail` with the issue of [upstreamIssueOf].
  ///
  /// A `2xx` status passes. A status in [accept] also passes: give the statuses that the app handles, for example
  /// `{404}`. This method does not throw.
  static Checked<int> check(
    String service,
    int status, {
    String? retryAfter,
    Set<int> accept = const {},
    Clock clock = const Clock.system(),
  }) => switch (upstreamIssueOf(service, status, retryAfter: retryAfter, accept: accept, clock: clock)) {
    final kind? => Fail(Issues.single(kind)),
    null => Pass(status),
  };
}

/// Gives the issue kind of the [status] of an answer of the [service], or `null` if the status passes.
///
/// | Status | Result |
/// |---|---|
/// | `2xx`, or a status in [accept] | `null` |
/// | `429`, `503` | `UpstreamUnavailable`, with the wait of the [retryAfter] header (see [retryAfterOf]) |
/// | Another status | `UpstreamFailed` with the status |
///
/// The response of a request with `UpstreamUnavailable` is `503`, with `Retry-After` if the wait is known. The
/// response with `UpstreamFailed` is `502`. A `4xx` is a decision of the app: put each `4xx` that the app handles
/// in [accept]. Each other `4xx` is a fault of the call, thus `UpstreamFailed`. The [clock] gives the current time
/// for a `Retry-After` that is a date.
IssueKind? upstreamIssueOf(
  String service,
  int status, {
  String? retryAfter,
  Set<int> accept = const {},
  Clock clock = const Clock.system(),
}) {
  if (accept.contains(status) || StatusClass.of(status) == .success) return null;
  if (status == 429 || status == 503) {
    return UpstreamUnavailable(service, retryAfter: retryAfterOf(retryAfter, clock: clock));
  }
  return UpstreamFailed(service, upstreamStatus: status);
}

/// Reads the value of a `Retry-After` header, or gives `null` if [header] is `null` or not correct.
///
/// RFC 9110 gives two forms:
///
/// - A number of seconds, for example `120`. A number with more than 9 digits is not correct.
/// - An HTTP date, for example `Sun, 06 Nov 1994 08:49:37 GMT`. The result is the time from now, from [clock], to
///   the date. A date in the past gives `Duration.zero`.
Duration? retryAfterOf(String? header, {Clock clock = const Clock.system()}) {
  final text = header?.trim();
  if (text == null || text.isEmpty) return null;
  if (_seconds.hasMatch(text)) return Duration(seconds: int.parse(text));
  final date = tryParseHttpDate(text, now: clock.now());
  if (date == null) return null;
  final wait = date.difference(clock.now());
  return wait.isNegative ? Duration.zero : wait;
}

final _seconds = RegExp(r'^\d{1,9}$');
