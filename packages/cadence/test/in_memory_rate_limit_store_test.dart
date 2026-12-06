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

  /// Consumes [checks] [count] times, one after the other, and gives the decisions.
  Future<List<RateLimitDecision>> consumeTimes(int count, List<RateLimitCheck> checks, DateTime now) async {
    final decisions = <RateLimitDecision>[];
    for (var i = 0; i < count; i++) {
      decisions.add(await consume(checks, now));
    }
    return decisions;
  }

  group('a fixed window of 3 requests', () {
    final limit = check('per-ip', 3);

    test('counts to the limit', () async {
      final decisions = [
        await consume([limit], t0),
        await consume([limit], t0.add(const Duration(seconds: 1))),
        await consume([limit], t0.add(const Duration(seconds: 2))),
      ];
      expect(decisions.map((decision) => (decision as Allowed).states.single.remaining), [2, 1, 0]);
    });

    test('refuses until the end of the window', () async {
      await consumeTimes(3, [limit], t0);
      final refused = await consume([limit], t0.add(const Duration(seconds: 20)));
      expect(refused, isA<Limited>().having((d) => d.retryAfter, 'retryAfter', const Duration(seconds: 40)));
      expect(refused.states.single.remaining, 0);
    });

    test('starts again at the end of the window', () async {
      await consumeTimes(3, [limit], t0);
      expect(await consume([limit], t0.add(const Duration(minutes: 1))), isA<Allowed>());
    });
  });

  test('concurrent requests never get more than the limit', () async {
    final limit = check('per-ip', 10, algorithm: .slidingWindow);
    final decisions = await Future.wait(List.generate(100, (_) => consume([limit], t0)));
    expect(decisions.whereType<Allowed>(), hasLength(10));
  });

  test('the cost of a request counts as that many requests', () async {
    final heavy = check('exports', 10, cost: 4);
    expect(await consume([heavy], t0), isA<Allowed>());
    expect(await consume([heavy], t0), isA<Allowed>());
    expect(await consume([heavy], t0), isA<Limited>());
    expect(await consume([check('exports', 10, cost: 2)], t0), isA<Allowed>(), reason: '8 + 2 is not more than 10');
  });

  group('a full sliding window of 10 requests', () {
    final limit = check('per-subject', 10, algorithm: .slidingWindow);
    final next = t0.add(const Duration(minutes: 1));
    setUp(() async => expect(await consumeTimes(10, [limit], t0), everyElement(isA<Allowed>())));

    test('gives the full weight to the previous window at the start of the next window', () async {
      final refused = await consume([limit], next);
      expect(refused, isA<Limited>().having((d) => d.retryAfter, 'retryAfter', const Duration(seconds: 6)));
      expect(await consume([limit], next.add(const Duration(seconds: 5))), isA<Limited>());
    });

    test('lets a request pass at the time that it gave', () async {
      final allowed = await consume([limit], next.add(const Duration(seconds: 6)));
      expect(allowed, isA<Allowed>());
      expect(allowed.states.single.remaining, 0);
    });

    test('forgets the old counts after two windows', () async {
      expect(await consume([limit], t0.add(const Duration(minutes: 3))), isA<Allowed>());
    });
  });

  group('a token bucket of 5 for each 10 seconds', () {
    final burst = check('burst', 5, per: const Duration(seconds: 10), algorithm: .tokenBucket);

    test('lets a burst through', () async {
      expect(await consumeTimes(5, [burst], t0), everyElement(isA<Allowed>()));
    });

    test('refuses after the burst, until the next token', () async {
      await consumeTimes(5, [burst], t0);
      final refused = await consume([burst], t0);
      expect(refused, isA<Limited>().having((d) => d.retryAfter, 'retryAfter', const Duration(seconds: 2)));
      expect(refused.states.single.resetIn, const Duration(seconds: 10));
    });

    test('refills at a constant rate', () async {
      await consumeTimes(5, [burst], t0);
      final later = t0.add(const Duration(seconds: 2));
      expect(await consumeTimes(2, [burst], later), [isA<Allowed>(), isA<Limited>()]);
    });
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

  group('a quota of 2 for each calendar month in UTC', () {
    final quota = RateLimitCheck.of(
      const WindowLimit.perTenant(2, every: .month, name: 'monthly', kind: .quota),
      bucket: 'monthly|t1',
    );
    final late = DateTime.utc(2026, 12, 31, 23, 59);
    setUp(() async => expect(await consumeTimes(2, [quota], late), everyElement(isA<Allowed>())));

    test('is a fixed window to the end of the month', () async {
      final refused = await consume([quota], late);
      expect(refused, isA<Limited>().having((d) => d.retryAfter, 'retryAfter', const Duration(minutes: 1)));
      expect(refused.states.single.window, const Duration(days: 31));
    });

    test('starts again on the first day of the next month', () async {
      expect(await consume([quota], DateTime.utc(2027)), isA<Allowed>());
    });
  });

  test('RateLimitCheck.of takes the size and the cost of a hook in place of the declaration', () {
    const limit = WindowLimit.perIp(10, per: Duration(minutes: 1), name: 'per-ip', cost: 2);
    final made = RateLimitCheck.of(limit, bucket: 'per-ip|x', size: 50, cost: 5);
    expect((made.policy, made.limit, made.cost, made.algorithm), ('per-ip', 50, 5, RateLimitAlgorithm.slidingWindow));
    expect(RateLimitCheck.of(limit, bucket: 'b').limit, 10);
  });

  group('with 1023 counters that end after a minute', () {
    setUp(() async {
      for (var i = 0; i < 1023; i++) {
        await store.consume([
          RateLimitCheck(policy: 'p', bucket: 'p|$i', limit: 1, per: const Duration(minutes: 1)),
        ], now: t0);
      }
    });

    test('the 1024th call removes the counters that ended', () async {
      expect(store.size, 1023);
      await store.consume([check('later', 1)], now: t0.add(const Duration(hours: 1)));
      expect(store.size, 1);
    });

    test('reset removes all counters', () async {
      store.reset();
      expect(store.size, 0);
      expect(await store.consume([check('later', 1)], now: t0), isPass());
    });
  });

  group('with 3000 keys that end one after the other', () {
    // A token bucket with a limit of 1 ends one period after the call. Thus key i ends after i + 1 seconds.
    setUp(() async {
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
    });

    for (final seconds in [1, 10, 1000, 2999]) {
      test('a call after $seconds s removes the $seconds keys that ended, and keeps its own key', () async {
        await store.consume([check('other', 1)], now: t0.add(Duration(seconds: seconds, milliseconds: 1)));
        expect(store.size, 3000 - seconds + 1);
      });
    }

    test('a call after all keys ended keeps only its own key', () async {
      await store.consume([check('other', 1)], now: t0.add(const Duration(hours: 2)));
      expect(store.size, 1);
    });
  });

  group('a key with a new window', () {
    final hourly = check('hourly', 3, per: const Duration(hours: 1));
    final next = t0.add(const Duration(hours: 1, minutes: 30));
    setUp(() async {
      await consume([hourly], t0);
      await consume([check('minute', 5)], t0);
      await consume([hourly], next);
    });

    test('keeps its counter, and the counters that ended go away', () async {
      expect(await consume([hourly], next.add(const Duration(minutes: 1))), isA<Allowed>());
      expect(store.size, 1);
    });

    test('counts to the limit of the new window', () async {
      await consume([hourly], next.add(const Duration(minutes: 1)));
      expect(await consume([hourly], next.add(const Duration(minutes: 2))), isA<Allowed>());
      expect(await consume([hourly], next.add(const Duration(minutes: 3))), isA<Limited>());
    });
  });
}
