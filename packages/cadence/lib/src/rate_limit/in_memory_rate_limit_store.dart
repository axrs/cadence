/// A rate limit store in the memory of one isolate.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'rate_limit_counting.dart';
import 'rate_limit_store.dart';

/// Counts the requests in the memory of this isolate.
///
/// Use it with one instance of shelf, with `cadence dev`, and in tests. If the app has more than one isolate or
/// instance, each one counts separately. Then the effective limit is the limit multiplied by the count of instances.
///
/// The store uses the time that the engine gives, so a test can move a `MkClock` forward. The store removes old
/// counters from time to time, so its memory does not grow without a limit.
final class InMemoryRateLimitStore implements RateLimitStore {
  /// Makes an empty store.
  InMemoryRateLimitStore();

  final Map<String, RateLimitCounter> _counters = {};
  var _calls = 0;

  /// The count of counters in the store. Use it in tests.
  int get size => _counters.length;

  /// Removes all counters. Use it between tests.
  void reset() => _counters.clear();

  @override
  Future<Checked<RateLimitDecision>> consume(List<RateLimitCheck> checks, {required DateTime now}) async {
    if (++_calls % _sweepEvery == 0) _sweep(now);
    final steps = [
      for (final check in checks) RateLimitCounting.step(check, now, _counters[RateLimitCounting.keyOf(check)]),
    ];
    final decision = RateLimitCounting.decide(checks, steps);
    if (decision is Allowed) {
      for (final (index, step) in steps.indexed) {
        // The lists have the same length, so the index is always in the range.
        // ignore: avoid-unsafe-collection-methods
        _counters[RateLimitCounting.keyOf(checks[index])] = step.next;
      }
    }
    return Pass(decision);
  }

  /// Removes the counters that ended before [now].
  void _sweep(DateTime now) => _counters.removeWhere((_, counter) => counter.expiresAt.isBefore(now));

  static const _sweepEvery = 1024;
}
