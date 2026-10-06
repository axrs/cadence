/// A rate limit store in the memory of one isolate.
library;

import 'dart:math' as math;

import 'package:cadence_contract/cadence_contract.dart';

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

  final Map<String, _Counter> _counters = {};
  var _calls = 0;

  /// The count of counters in the store. Use it in tests.
  int get size => _counters.length;

  /// Removes all counters. Use it between tests.
  void reset() => _counters.clear();

  @override
  Future<Checked<RateLimitDecision>> consume(List<RateLimitCheck> checks, {required DateTime now}) async {
    if (++_calls % _sweepEvery == 0) _sweep(now);
    final steps = [for (final check in checks) _step(check, now)];
    final refused = [
      for (final (index, step) in steps.indexed)
        if (!step.allowed) (checks[index], step),
    ];
    final states = [for (final (index, step) in steps.indexed) step.state(checks[index])];
    if (refused.isEmpty) {
      for (final (index, step) in steps.indexed) {
        _counters[_keyOf(checks[index])] = step.next;
      }
      return Pass(Allowed(states));
    }
    final (check, step) = refused.reduce((a, b) => b.$2.retryAfter > a.$2.retryAfter ? b : a);
    return Pass(Limited(states, policy: check.policy, retryAfter: step.retryAfter));
  }

  /// Removes the counters that ended before [now].
  void _sweep(DateTime now) => _counters.removeWhere((_, counter) => counter.expiresAt.isBefore(now));

  static const _sweepEvery = 1024;

  static String _keyOf(RateLimitCheck check) => '${_algorithmOf(check).name}|${check.bucket}';

  static RateLimitAlgorithm _algorithmOf(RateLimitCheck check) =>
      check.every == null ? check.algorithm : RateLimitAlgorithm.fixedWindow;

  _Step _step(RateLimitCheck check, DateTime now) {
    final counter = _counters[_keyOf(check)];
    return switch (_algorithmOf(check)) {
      RateLimitAlgorithm.fixedWindow => _fixed(check, now, counter),
      RateLimitAlgorithm.slidingWindow => _sliding(check, now, counter),
      RateLimitAlgorithm.tokenBucket => _bucket(check, now, counter),
    };
  }

  /// The start and the end of the window of [check] that contains [now].
  static (DateTime, DateTime) _windowOf(RateLimitCheck check, DateTime now) {
    if (check.every case final every?) return calendarWindow(every, now);
    final length = check.per!.inMicroseconds;
    final micros = now.microsecondsSinceEpoch;
    final start = DateTime.fromMicrosecondsSinceEpoch(micros - micros % length, isUtc: true);
    return (start, start.add(check.per!));
  }

  static _Step _fixed(RateLimitCheck check, DateTime now, _Counter? counter) {
    final (start, end) = _windowOf(check, now);
    final count = counter is _Window && counter.start == start ? counter.current : 0;
    final allowed = count + check.cost <= check.limit;
    final used = allowed ? count + check.cost : count;
    final resetIn = end.difference(now);
    return _Step(
      allowed: allowed,
      next: _Window(start, used, 0, expiresAt: end),
      remaining: check.limit - used,
      resetIn: used == 0 ? Duration.zero : resetIn,
      retryAfter: resetIn,
      window: end.difference(start),
    );
  }

  static _Step _sliding(RateLimitCheck check, DateTime now, _Counter? counter) {
    final (start, end) = _windowOf(check, now);
    final length = check.per!.inMicroseconds;
    final (previous, current) = switch (counter) {
      _Window(start: final at, :final current, :final previous) when at == start => (previous, current),
      _Window(start: final at, :final current) when at == start.subtract(check.per!) => (current, 0),
      _ => (0, 0),
    };
    final left = end.difference(now).inMicroseconds;
    final estimate = previous * left / length + current;
    final allowed = estimate + check.cost <= check.limit;
    final used = allowed ? current + check.cost : current;
    // The count is full again when the current window has no weight, one window after its end.
    final resetIn = used > 0 ? left + length : (previous > 0 ? left : 0);
    return _Step(
      allowed: allowed,
      next: _Window(start, used, previous, expiresAt: end.add(check.per!)),
      remaining: (check.limit - previous * left / length - used).floor(),
      resetIn: Duration(microseconds: resetIn),
      retryAfter: Duration(microseconds: _slidingWait(check, previous, current, left, length)),
      window: check.per!,
    );
  }

  /// The microseconds until `previous * weight + current + cost` is not more than the limit.
  static int _slidingWait(RateLimitCheck check, int previous, int current, int left, int length) {
    final (limit, cost) = (check.limit, check.cost);
    // In the current window, only the weight of the previous window goes down.
    if (current + cost <= limit && previous > 0) {
      final wait = ((previous * left / length + current + cost - limit) * length / previous).ceil();
      if (wait <= left) return math.max(wait, 0);
    }
    // In the next window, the current count becomes the previous count, and its weight goes down.
    if (cost > limit) return left + length;
    final next = current == 0 ? 0 : (length - (limit - cost) * length / current).ceil();
    return left + math.max(next, 0);
  }

  static _Step _bucket(RateLimitCheck check, DateTime now, _Counter? counter) {
    final length = check.per!.inMicroseconds;
    final rate = check.limit / length;
    final tokens = switch (counter) {
      _Bucket(:final tokens, :final at) => math.min(
        check.limit.toDouble(),
        tokens + now.difference(at).inMicroseconds * rate,
      ),
      _ => check.limit.toDouble(),
    };
    final allowed = tokens >= check.cost;
    final after = allowed ? tokens - check.cost : tokens;
    final full = Duration(microseconds: ((check.limit - after) / rate).ceil());
    return _Step(
      allowed: allowed,
      next: _Bucket(after, now, expiresAt: now.add(full)),
      remaining: after.floor(),
      resetIn: full,
      retryAfter: check.cost > check.limit
          ? check.per!
          : Duration(microseconds: math.max(((check.cost - tokens) / rate).ceil(), 0)),
      window: check.per!,
    );
  }
}

/// The result of one check before the store keeps it.
final class _Step {
  _Step({
    required this.allowed,
    required this.next,
    required int remaining,
    required this.resetIn,
    required this.retryAfter,
    required this.window,
  }) : remaining = math.max(remaining, 0);

  final bool allowed;
  final _Counter next;
  final int remaining;
  final Duration resetIn;
  final Duration retryAfter;
  final Duration window;

  PolicyState state(RateLimitCheck check) => PolicyState(
    policy: check.policy,
    limit: check.limit,
    window: window,
    remaining: remaining,
    resetIn: resetIn,
  );
}

/// The state of one counter.
sealed class _Counter {
  const _Counter({required this.expiresAt});

  /// The time after which the counter has no effect.
  final DateTime expiresAt;
}

/// The counts of a fixed window or of a sliding window.
final class _Window extends _Counter {
  const _Window(this.start, this.current, this.previous, {required super.expiresAt});

  final DateTime start;
  final int current;
  final int previous;
}

/// The tokens of a token bucket.
final class _Bucket extends _Counter {
  const _Bucket(this.tokens, this.at, {required super.expiresAt});

  final double tokens;
  final DateTime at;
}
