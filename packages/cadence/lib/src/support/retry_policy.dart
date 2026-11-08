/// The retry policy: how many attempts, and how long to wait between them.
library;

import 'dart:math';

final _random = Random();

/// The time to wait before each retry.
final class Backoff {
  /// Waits [first] before the first retry, and two times longer before each next retry, to [max] at most.
  ///
  /// If [jitter] is `true`, each wait is a random time between half of the delay and the full delay. Then the
  /// retries of many callers do not come at the same time.
  const Backoff.exponential({required this.first, required this.max, this.jitter = true});

  /// Does not wait. Use it in tests.
  const Backoff.none() : first = Duration.zero, max = Duration.zero, jitter = false;

  /// The wait before the first retry.
  final Duration first;

  /// The longest wait.
  final Duration max;

  /// Whether each wait is a random part of the delay.
  final bool jitter;

  /// The wait before the retry [retry], which starts at 1. The [random] gives the jitter.
  Duration delay(int retry, {Random? random}) {
    var delay = first;
    for (var i = 1; i < retry && delay < max; i++) {
      delay *= 2;
    }
    if (delay > max) delay = max;
    if (!jitter || delay == .zero) return delay;
    final half = delay.inMicroseconds ~/ 2;
    // `Random.nextInt` accepts a maximum of 2^32, which is about 72 minutes in microseconds. Use a double, so that
    // a long delay does not throw.
    final extra = ((random ?? _random).nextDouble() * (half + 1)).floor();
    return Duration(microseconds: half + (extra > half ? half : extra));
  }

  @override
  String toString() => jitter ? 'Backoff.exponential($first, $max)' : 'Backoff($first, $max)';
}

/// How many times to do an operation, and how long to wait between the attempts.
final class RetryPolicy {
  /// Makes the policy. The defaults are 3 attempts, and a wait from 20 ms to 200 ms with jitter.
  ///
  /// A [maxAttempts] below 1 counts as 1.
  const RetryPolicy({
    this.maxAttempts = 3,
    this.backoff = const Backoff.exponential(first: Duration(milliseconds: 20), max: Duration(milliseconds: 200)),
  });

  /// Does each operation one time only.
  const RetryPolicy.none() : maxAttempts = 1, backoff = const Backoff.none();

  /// The maximum number of attempts, also the first attempt.
  final int maxAttempts;

  /// The wait before each retry.
  final Backoff backoff;

  /// The number of attempts: [maxAttempts], or 1 if it is below 1.
  int get attempts => maxAttempts < 1 ? 1 : maxAttempts;

  @override
  String toString() => 'RetryPolicy($maxAttempts, $backoff)';
}
