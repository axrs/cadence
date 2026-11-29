/// The counting of the rate limits, shared by each rate limit store.
library;

import 'dart:math' as math;

import 'package:cadence_contract/cadence_contract.dart';

import 'rate_limit_store.dart';

/// The arithmetic of the three algorithms of the rate limits. It does no I/O.
///
/// A store reads the counter of each check, calls [step] for each check, and calls [decide]. If the decision is
/// [Allowed], the store keeps the `next` counter of each step in one atomic write. Thus each store counts the same.
abstract final class RateLimitCounting {
  /// The key of the counter of [check]: the algorithm and the bucket. Two checks with one key share a counter.
  static String keyOf(RateLimitCheck check) => '${_algorithmOf(check).name}|${check.bucket}';

  /// Decides one request from the [steps] of its [checks], in the same sequence.
  ///
  /// If each step allows the request, the result is [Allowed]. Else, the result is [Limited] with the policy that
  /// has the longest wait. Keep the `next` counter of each step only for [Allowed].
  static RateLimitDecision decide(List<RateLimitCheck> checks, List<RateLimitStep> steps) {
    final states = [for (final (index, step) in steps.indexed) step.state(checks[index])];
    final refused = [
      for (final (index, step) in steps.indexed)
        if (!step.allowed) (checks[index], step),
    ];
    if (refused.isEmpty) return Allowed(states);
    final (check, step) = refused.reduce((a, b) => b.$2.retryAfter > a.$2.retryAfter ? b : a);
    return Limited(states, policy: check.policy, retryAfter: step.retryAfter);
  }

  static RateLimitAlgorithm _algorithmOf(RateLimitCheck check) => check.every == null ? check.algorithm : .fixedWindow;

  /// Gives the step of [check] at the time [now], from the [counter] of the store, or `null` for a new counter.
  static RateLimitStep step(RateLimitCheck check, DateTime now, RateLimitCounter? counter) {
    return switch (_algorithmOf(check)) {
      .fixedWindow => _fixed(check, now, counter),
      .slidingWindow => _sliding(check, now, counter),
      .tokenBucket => _bucket(check, now, counter),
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

  static RateLimitStep _fixed(RateLimitCheck check, DateTime now, RateLimitCounter? counter) {
    final (start, end) = _windowOf(check, now);
    final count = counter is WindowCounter && counter.start == start ? counter.current : 0;
    final allowed = count + check.cost <= check.limit;
    final used = allowed ? count + check.cost : count;
    final resetIn = end.difference(now);
    return RateLimitStep(
      allowed: allowed,
      next: WindowCounter(start, used, 0, expiresAt: end),
      remaining: check.limit - used,
      resetIn: used == 0 ? .zero : resetIn,
      retryAfter: resetIn,
      window: end.difference(start),
    );
  }

  static RateLimitStep _sliding(RateLimitCheck check, DateTime now, RateLimitCounter? counter) {
    final (start, end) = _windowOf(check, now);
    final (previous, current) = _countsOf(check, counter, start: start);
    final (left, length) = (end.difference(now).inMicroseconds, check.per!.inMicroseconds);
    final estimate = previous * left / length + current;
    final allowed = estimate + check.cost <= check.limit;
    final used = allowed ? current + check.cost : current;
    // The count is full again when the current window has no weight, one window after its end.
    final resetIn = used > 0 ? left + length : (previous > 0 ? left : 0);
    final wait = _slidingWait(check, previous, current, left: left, length: length);
    return RateLimitStep(
      allowed: allowed,
      next: WindowCounter(start, used, previous, expiresAt: end.add(check.per!)),
      remaining: (check.limit - previous * left / length - used).floor(),
      resetIn: Duration(microseconds: resetIn),
      retryAfter: Duration(microseconds: wait),
      window: check.per!,
    );
  }

  /// Gives the count of the previous window and of the current window that starts at [start].
  static (int, int) _countsOf(RateLimitCheck check, RateLimitCounter? counter, {required DateTime start}) =>
      switch (counter) {
        WindowCounter(start: final at, :final current, :final previous) when at == start => (previous, current),
        WindowCounter(start: final at, :final current) when at == start.subtract(check.per!) => (current, 0),
        WindowCounter() || BucketCounter() || null => (0, 0),
      };

  /// The microseconds until `previous * weight + current + cost` is not more than the limit.
  static int _slidingWait(RateLimitCheck check, int previous, int current, {required int left, required int length}) {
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

  static RateLimitStep _bucket(RateLimitCheck check, DateTime now, RateLimitCounter? counter) {
    if (check.limit < 1) return _emptyBucket(check, now);
    final rate = check.limit / check.per!.inMicroseconds;
    final tokens = _tokensOf(check, now, counter, rate: rate);
    final allowed = tokens >= check.cost;
    final after = allowed ? tokens - check.cost : tokens;
    final full = Duration(microseconds: ((check.limit - after) / rate).ceil());
    return RateLimitStep(
      allowed: allowed,
      next: BucketCounter(after, now, expiresAt: now.add(full)),
      remaining: after.floor(),
      resetIn: full,
      retryAfter: check.cost > check.limit
          ? check.per!
          : Duration(microseconds: math.max(((check.cost - tokens) / rate).ceil(), 0)),
      window: check.per!,
    );
  }

  /// Gives the tokens of the bucket at the time [now]: the tokens of the [counter], and the tokens that the [rate]
  /// added after it. A new bucket is full.
  static double _tokensOf(RateLimitCheck check, DateTime now, RateLimitCounter? counter, {required double rate}) =>
      switch (counter) {
        BucketCounter(:final tokens, :final at) => math.min(
          check.limit.toDouble(),
          tokens + now.difference(at).inMicroseconds * rate,
        ),
        WindowCounter() || null => check.limit.toDouble(),
      };

  /// Gives the step of a bucket of 0, which refuses each request, as a window of 0 does.
  ///
  /// A size hook can give 0, for example for a plan that is suspended. A bucket of 0 has no rate, so do not divide.
  static RateLimitStep _emptyBucket(RateLimitCheck check, DateTime now) => RateLimitStep(
    allowed: false,
    next: BucketCounter(0, now, expiresAt: now.add(check.per!)),
    remaining: 0,
    resetIn: check.per!,
    retryAfter: check.per!,
    window: check.per!,
  );
}

/// The result of one check before the store keeps it.
final class RateLimitStep {
  /// Makes the step.
  RateLimitStep({
    required this.allowed,
    required this.next,
    required int remaining,
    required this.resetIn,
    required this.retryAfter,
    required this.window,
  }) : remaining = math.max(remaining, 0);

  /// Whether the check lets the request through.
  final bool allowed;

  /// The counter to keep if the request is [Allowed].
  final RateLimitCounter next;

  /// The count that the caller can still use. It is never less than 0.
  final int remaining;

  /// The time until the count is full again.
  final Duration resetIn;

  /// The time until the check lets the request through.
  final Duration retryAfter;

  /// The length of the window.
  final Duration window;

  /// The state of the policy of [check] after this step.
  PolicyState state(RateLimitCheck check) => .new(
    policy: check.policy,
    limit: check.limit,
    window: window,
    remaining: remaining,
    resetIn: resetIn,
  );
}

/// The state of one counter, as a store keeps it.
sealed class RateLimitCounter {
  const RateLimitCounter({required this.expiresAt});

  /// The time after which the counter has no effect.
  final DateTime expiresAt;
}

/// The counts of a fixed window or of a sliding window.
final class WindowCounter extends RateLimitCounter {
  /// Makes the counter of the window that starts at [start].
  const WindowCounter(this.start, this.current, this.previous, {required super.expiresAt});

  /// The start of the current window.
  final DateTime start;

  /// The count in the current window.
  final int current;

  /// The count in the previous window. A fixed window keeps `0`.
  final int previous;
}

/// The tokens of a token bucket.
final class BucketCounter extends RateLimitCounter {
  /// Makes the counter with [tokens] at the time [at].
  const BucketCounter(this.tokens, this.at, {required super.expiresAt});

  /// The tokens at the time [at].
  final double tokens;

  /// The time of the last change.
  final DateTime at;
}
