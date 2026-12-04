import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

final t0 = DateTime.utc(2026, 12, 8, 10);

RateLimitCheck check(
  String policy,
  int limit, {
  Duration per = const Duration(minutes: 1),
  int cost = 1,
  RateLimitAlgorithm algorithm = .fixedWindow,
}) => RateLimitCheck(
  policy: policy,
  bucket: '$policy|203.0.113.7',
  limit: limit,
  per: per,
  cost: cost,
  algorithm: algorithm,
);

void main() {
  late InMemoryRateLimitStore store;
  setUp(() => store = InMemoryRateLimitStore());

  Future<RateLimitDecision> consume(List<RateLimitCheck> checks, DateTime now) async =>
      (await store.consume(checks, now: now)).valueOrNull!;

  test('a fixed window counts to the limit, refuses until the end of the window, then starts again', () async {
    final limit = check('per-ip', 3);
    final remaining = [
      for (var i = 0; i < 3; i++)
        ((await consume([limit], t0.add(Duration(seconds: i)))) as Allowed).states.single.remaining,
    ];
    expect(remaining, [2, 1, 0]);
    final refused = await consume([limit], t0.add(const Duration(seconds: 20)));
    expect(refused, isA<Limited>().having((d) => d.retryAfter, 'retryAfter', const Duration(seconds: 40)));
    expect(refused.states.single.remaining, 0);
    expect(await consume([limit], t0.add(const Duration(minutes: 1))), isA<Allowed>());
  });

  test('concurrent requests never get more than the limit', () async {
    final limit = check('per-ip', 10, algorithm: .slidingWindow);
    final decisions = await Future.wait([
      for (var i = 0; i < 100; i++) consume([limit], t0),
    ]);
    expect(decisions.whereType<Allowed>(), hasLength(10));
  });

  test('the cost of a request counts as that many requests', () async {
    final heavy = check('exports', 10, cost: 4);
    expect(await consume([heavy], t0), isA<Allowed>());
    expect(await consume([heavy], t0), isA<Allowed>());
    expect(await consume([heavy], t0), isA<Limited>());
    expect(await consume([check('exports', 10, cost: 2)], t0), isA<Allowed>(), reason: '8 + 2 is not more than 10');
  });

  test('a sliding window gives weight to the previous window, and says when a request can pass', () async {
    final limit = check('per-subject', 10, algorithm: .slidingWindow);
    for (var i = 0; i < 10; i++) {
      expect(await consume([limit], t0), isA<Allowed>());
    }
    // At the start of the next window, the previous window has its full weight.
    final next = t0.add(const Duration(minutes: 1));
    final refused = await consume([limit], next);
    expect(refused, isA<Limited>().having((d) => d.retryAfter, 'retryAfter', const Duration(seconds: 6)));
    expect(await consume([limit], next.add(const Duration(seconds: 5))), isA<Limited>());
    final allowed = await consume([limit], next.add(const Duration(seconds: 6)));
    expect(allowed, isA<Allowed>());
    expect(allowed.states.single.remaining, 0);
    expect(await consume([limit], t0.add(const Duration(minutes: 3))), isA<Allowed>(), reason: 'the old counts end');
  });

  test('a token bucket lets a burst through, then refills at a constant rate', () async {
    final burst = check('burst', 5, per: const Duration(seconds: 10), algorithm: .tokenBucket);
    for (var i = 0; i < 5; i++) {
      expect(await consume([burst], t0), isA<Allowed>());
    }
    final refused = await consume([burst], t0);
    expect(refused, isA<Limited>().having((d) => d.retryAfter, 'retryAfter', const Duration(seconds: 2)));
    expect(refused.states.single.resetIn, const Duration(seconds: 10));
    expect(await consume([burst], t0.add(const Duration(seconds: 2))), isA<Allowed>());
    expect(await consume([burst], t0.add(const Duration(seconds: 2))), isA<Limited>());
  });

  test('a token bucket with a size of 0 refuses each request, and does not throw', () async {
    final none = check('none', 0, per: const Duration(minutes: 1), algorithm: .tokenBucket);
    final refused = await consume([none], t0);
    expect(refused, isA<Limited>().having((d) => d.retryAfter, 'retryAfter', const Duration(minutes: 1)));
    expect(await consume([none], t0.add(const Duration(hours: 1))), isA<Limited>());
  });

  test('the policies of one request are atomic: a refused request is counted by no policy', () async {
    final wide = check('wide', 5);
    final narrow = check('narrow', 1);
    expect(await consume([wide, narrow], t0), isA<Allowed>());
    final refused = await consume([wide, narrow], t0);
    expect(refused, isA<Limited>().having((d) => d.policy, 'policy', 'narrow'));
    expect(refused.states.map((s) => s.remaining), [3, 0], reason: 'the state if the request had passed');
    final after = await consume([wide], t0);
    expect(after.states.single.remaining, 3, reason: 'wide counted the first and the third request only');
  });

  test('if more than one policy refuses, the decision names the one with the longest wait', () async {
    final minute = check('minute', 1);
    final hour = check('hour', 1, per: const Duration(hours: 1));
    await consume([minute, hour], t0);
    final refused = await consume([minute, hour], t0.add(const Duration(seconds: 30)));
    expect(
      refused,
      isA<Limited>()
          .having((d) => d.policy, 'policy', 'hour')
          .having((d) => d.retryAfter, 'retryAfter', const Duration(minutes: 59, seconds: 30)),
    );
  });

  test('a calendar month in UTC is a fixed window that starts on the first day of the month', () async {
    final quota = RateLimitCheck.of(
      const WindowLimit.perTenant(2, every: .month, name: 'monthly', kind: .quota),
      bucket: 'monthly|t1',
    );
    final late = DateTime.utc(2026, 12, 31, 23, 59);
    expect(await consume([quota], late), isA<Allowed>());
    expect(await consume([quota], late), isA<Allowed>());
    final refused = await consume([quota], late);
    expect(refused, isA<Limited>().having((d) => d.retryAfter, 'retryAfter', const Duration(minutes: 1)));
    expect(refused.states.single.window, const Duration(days: 31));
    expect(await consume([quota], DateTime.utc(2027)), isA<Allowed>());
  });

  test('RateLimitCheck.of takes the size and the cost of a hook in place of the declaration', () {
    const limit = WindowLimit.perIp(10, per: Duration(minutes: 1), name: 'per-ip', cost: 2);
    final made = RateLimitCheck.of(limit, bucket: 'per-ip|x', size: 50, cost: 5);
    expect((made.policy, made.limit, made.cost, made.algorithm), ('per-ip', 50, 5, RateLimitAlgorithm.slidingWindow));
    expect(RateLimitCheck.of(limit, bucket: 'b').limit, 10);
  });

  test('old counters go away, and reset removes all counters', () async {
    for (var i = 0; i < 1023; i++) {
      await store.consume([
        RateLimitCheck(policy: 'p', bucket: 'p|$i', limit: 1, per: const Duration(minutes: 1)),
      ], now: t0);
    }
    expect(store.size, 1023);
    await store.consume([check('later', 1)], now: t0.add(const Duration(hours: 1)));
    expect(store.size, 1, reason: 'the 1024th call removes the counters that ended');
    store.reset();
    expect(store.size, 0);
    expect(await store.consume([check('later', 1)], now: t0), isPass());
  });

  test('each call removes the counters that ended, also with many keys', () async {
    // A token bucket with a limit of 1 ends one period after the call. Thus key i ends after i + 1 seconds.
    for (var i = 0; i < 3000; i++) {
      await store.consume([
        RateLimitCheck(
          policy: 'p',
          bucket: 'p|$i',
          limit: 1,
          per: Duration(seconds: i + 1),
          algorithm: .tokenBucket,
        ),
      ], now: t0);
    }
    expect(store.size, 3000);
    for (final seconds in [1, 10, 1000, 2999]) {
      await store.consume([check('other', 1)], now: t0.add(Duration(seconds: seconds, milliseconds: 1)));
      expect(store.size, 3000 - seconds + 1, reason: 'after $seconds s, $seconds keys ended; other is live');
    }
    await store.consume([check('other', 1)], now: t0.add(const Duration(hours: 2)));
    expect(store.size, 1);
  });

  test('a key with a new window keeps its counter until the end of the new window', () async {
    final hourly = check('hourly', 3, per: const Duration(hours: 1));
    await consume([hourly], t0);
    await consume([check('minute', 5)], t0);
    final next = t0.add(const Duration(hours: 1, minutes: 30));
    expect(await consume([hourly], next), isA<Allowed>());
    expect(await consume([hourly], next.add(const Duration(minutes: 1))), isA<Allowed>());
    expect(store.size, 1, reason: 'the counter of minute ended; hourly has a new window');
    expect(await consume([hourly], next.add(const Duration(minutes: 2))), isA<Allowed>());
    expect(await consume([hourly], next.add(const Duration(minutes: 3))), isA<Limited>());
  });
}
