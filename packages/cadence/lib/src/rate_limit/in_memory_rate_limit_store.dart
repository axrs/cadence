/// A rate limit store in the memory of one isolate.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'expiry_queue.dart';
import 'rate_limit_counting.dart';
import 'rate_limit_store.dart';

/// Counts the requests in the memory of this isolate.
///
/// Use it with one instance of shelf, with `cadence dev`, and in tests. If the app has more than one isolate or
/// instance, each one counts separately. Then the effective limit is the limit multiplied by the count of instances.
///
/// The store uses the time that the engine gives, so a test can move a `MkClock` forward. At each call, the store
/// removes the counters that ended, so its memory does not grow without a limit. It keeps the expiry times in a
/// priority queue, so the removal costs `O(log K)` for each counter that ended, for `K` counters.
final class InMemoryRateLimitStore implements RateLimitStore {
  /// Makes an empty store.
  InMemoryRateLimitStore();

  final Map<String, RateLimitCounter> _counters = {};
  final ExpiryQueue _expiries = ExpiryQueue();

  /// The count of counters in the store. Use it in tests.
  int get size => _counters.length;

  /// Removes all counters. Use it between tests.
  void reset() {
    _counters.clear();
    _expiries.clear();
  }

  @override
  Future<Checked<RateLimitDecision>> consume(List<RateLimitCheck> checks, {required DateTime now}) async {
    _removeEnded(now);
    final steps = [
      for (final check in checks) RateLimitCounting.step(check, now, _counters[RateLimitCounting.keyOf(check)]),
    ];
    final decision = RateLimitCounting.decide(checks, steps);
    if (decision is Allowed) {
      for (final (index, step) in steps.indexed) {
        // The lists have the same length, so the index is always in the range.
        // ignore: avoid-unsafe-collection-methods
        _keep(RateLimitCounting.keyOf(checks[index]), step.next);
      }
    }
    return Pass(decision);
  }

  /// Removes the counters that ended before [now].
  void _removeEnded(DateTime now) {
    for (final key in _expiries.takeBefore(now)) {
      _counters.remove(key);
    }
  }

  void _keep(String key, RateLimitCounter counter) {
    _counters[key] = counter;
    _expiries.put(key, counter.expiresAt);
  }
}
