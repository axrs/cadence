/// The store that counts the requests for the rate limits.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// One limit to check for one request: the counter [bucket], the size [limit] and the window.
///
/// Give exactly one window: [per] or [every]. A calendar window ([every]) always uses
/// `RateLimitAlgorithm.fixedWindow`, because its length changes from month to month.
final class RateLimitCheck {
  /// Makes the check of the policy [policy] for the counter [bucket].
  const RateLimitCheck({
    required this.policy,
    required this.bucket,
    required this.limit,
    this.per,
    this.every,
    this.cost = 1,
    this.algorithm = RateLimitAlgorithm.slidingWindow,
  });

  /// Makes the check of the declaration [limit] for the counter [bucket].
  ///
  /// The [size] replaces the limit of the declaration, for example the size from a size hook.
  RateLimitCheck.of(WindowLimit limit, {required this.bucket, int? size, int? cost})
    : policy = limit.name,
      limit = size ?? limit.limit,
      per = limit.per,
      every = limit.every,
      cost = cost ?? limit.cost,
      algorithm = limit.effectiveAlgorithm;

  /// The name of the policy, for the headers and the issues.
  final String policy;

  /// The name of the counter, for example `per-ip|203.0.113.7`. Two checks with the same bucket use one counter.
  final String bucket;

  /// The most requests in a window.
  final int limit;

  /// The length of the window, or `null` for a calendar window.
  final Duration? per;

  /// The calendar window, or `null` for a window of a fixed length.
  final CalendarWindow? every;

  /// The count that the request adds.
  final int cost;

  /// How the store counts.
  final RateLimitAlgorithm algorithm;

  /// The length of the window at the time [now]. For a calendar window, it is the length of the current day or month.
  Duration windowAt(DateTime now) {
    if (per case final per?) return per;
    final (start, end) = calendarWindow(every!, now);
    return end.difference(start);
  }
}

/// The start and the end of the calendar [window] that contains [now], in UTC.
(DateTime, DateTime) calendarWindow(CalendarWindow window, DateTime now) {
  final utc = now.toUtc();
  return switch (window) {
    .day => (DateTime.utc(utc.year, utc.month, utc.day), DateTime.utc(utc.year, utc.month, utc.day + 1)),
    .month => (DateTime.utc(utc.year, utc.month), DateTime.utc(utc.year, utc.month + 1)),
  };
}

/// The state of one policy after a decision.
final class PolicyState {
  /// Makes the state of the policy [policy].
  const PolicyState({
    required this.policy,
    required this.limit,
    required this.window,
    required this.remaining,
    required this.resetIn,
  });

  /// The name of the policy.
  final String policy;

  /// The most requests in a window.
  final int limit;

  /// The length of the window.
  final Duration window;

  /// The count that the caller can still use in this window. It is never less than 0.
  final int remaining;

  /// The time until the count is at the full [limit] again.
  final Duration resetIn;

  @override
  String toString() => 'PolicyState($policy, remaining: $remaining of $limit, resetIn: $resetIn)';
}

/// The result of a check of all policies of one request.
sealed class RateLimitDecision {
  const RateLimitDecision(this.states);

  /// The state of each policy, in the sequence of the checks.
  final List<PolicyState> states;
}

/// All policies let the request through. The store counted the request in each policy.
final class Allowed extends RateLimitDecision {
  /// Makes the decision with the [states].
  const Allowed(super.states);

  @override
  String toString() => 'Allowed($states)';
}

/// One policy or more refused the request. The store did not count the request in any policy.
final class Limited extends RateLimitDecision {
  /// Makes the decision: the policy [policy] refused the request, and the caller can try again after [retryAfter].
  const Limited(super.states, {required this.policy, required this.retryAfter});

  /// The name of the policy that refused the request. If more than one refused it, the one with the longest wait.
  final String policy;

  /// The time until the request can pass all policies.
  final Duration retryAfter;

  @override
  String toString() => 'Limited($policy, retryAfter: $retryAfter)';
}

/// Counts the requests of the rate limits.
///
/// Each method gives a `Fail` for a failure of the store and does not throw. The engine then uses
/// `RateLimits.onStoreFailure`.
abstract interface class RateLimitStore {
  /// Checks all [checks] of one request at the time [now], as one atomic operation.
  ///
  /// If all policies let the request through, the store adds the cost to each counter and gives [Allowed]. If one
  /// policy refuses the request, the store adds the cost to no counter and gives [Limited]. Thus a request cannot
  /// use one policy and then fail another.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<RateLimitDecision>> consume(List<RateLimitCheck> checks, {required DateTime now});
}
