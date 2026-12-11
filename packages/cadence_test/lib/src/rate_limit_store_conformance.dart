/// The conformance suite of the rate-limit stores.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart';
import 'package:test_api/scaffolding.dart' show group, test;
import 'store_conformance_group.dart';

/// A store in a conformance test.
abstract interface class RateLimitStoreUnderTest {
  /// The store. Each test gets a new, empty store.
  ///
  /// The store must get a decision for each request of a burst at the same time. A store that tries again after a
  /// changed counter must try enough times for 20 requests.
  RateLimitStore get store;

  /// Removes the data of the store after the test.
  Future<void> close();
}

/// Runs the conformance suite on a store that [build] makes. The suite calls [build] one time for each test.
///
/// The suite gives the time of each request to the store. It sends the same requests to the store and to an
/// `InMemoryRateLimitStore`, and compares each decision. A decision has the remaining count and the reset time of
/// each policy. A limited decision also has the policy and the time to wait. The suite checks these rules:
///
/// - Each algorithm counts a burst and a cost, and its window ends at the correct time.
/// - A calendar window counts to the end of the day.
/// - If one policy limits a request, the request counts in no policy.
/// - Requests at the same time never pass more than the limit.
///
/// ```dart
/// runRateLimitStoreConformance('InMemoryRateLimitStore', () async => InMemoryRateLimitStoreUnderTest());
/// ```
void runRateLimitStoreConformance(String name, Future<RateLimitStoreUnderTest> Function() build) =>
    storeConformanceGroup(
      '$name rate-limit store conformance',
      build,
      close: (underTest) => underTest.close(),
      tests: (current) {
        final suite = _RateLimitSuite(current);
        for (final algorithm in RateLimitAlgorithm.values) {
          group(algorithm.name, () => _algorithmTests(suite, algorithm));
        }
        test('a calendar window and a cost get the same decisions as the memory store', suite.calendarWindow);
        test('requests at the same time never pass more than the limit', suite.sameTimeStaysInLimit);
      },
    );

/// The tests that run one time for each [algorithm].
void _algorithmTests(_RateLimitSuite suite, RateLimitAlgorithm algorithm) {
  test('a burst gets the same decisions as the memory store', () => suite.burst(algorithm));
  test('a cost gets the same decisions as the memory store', () => suite.cost(algorithm));
  test('if one policy limits the request, no policy counts it', () => suite.oneLimitsAll(algorithm));
}

/// The time of the first request in the suite.
final _start = DateTime.utc(2026, 12, 9, 10, 0, 7);

/// The times of a burst: five requests, then requests in the next windows.
const _burst = [
  Duration.zero,
  Duration(seconds: 1),
  Duration(seconds: 2),
  Duration(seconds: 3),
  Duration(seconds: 4),
  Duration(seconds: 40),
  Duration(seconds: 70),
  Duration(seconds: 75),
  Duration(minutes: 3),
];

/// The steps and the tests of [runRateLimitStoreConformance]. Each test gets the store of the current test.
final class _RateLimitSuite {
  _RateLimitSuite(this._underTest);

  final RateLimitStoreUnderTest Function() _underTest;

  /// The store of the current test.
  RateLimitStore get store => _underTest().store;

  /// Gives a check of the [policy] for one client.
  RateLimitCheck check(
    String policy, {
    int limit = 3,
    Duration per = const Duration(minutes: 1),
    CalendarWindow? every,
    int cost = 1,
    RateLimitAlgorithm algorithm = .slidingWindow,
  }) => .new(
    policy: policy,
    bucket: '$policy|per-ip|203.0.113.7',
    limit: limit,
    per: every == null ? per : null,
    every: every,
    cost: cost,
    algorithm: algorithm,
  );

  /// Sends the [checks] at each of the [times] to the store and to an `InMemoryRateLimitStore`.
  Future<void> sameAsMemory(List<RateLimitCheck> checks, List<Duration> times, {InMemoryRateLimitStore? memory}) async {
    final expected = memory ?? InMemoryRateLimitStore();
    for (final at in times) {
      final now = _start.add(at);
      final decision = _describe(await expected.consume(checks, now: now));
      expect(_describe(await store.consume(checks, now: now)), decision, reason: 'at $at');
    }
  }

  /// The test: a burst gets the same decisions as the memory store.
  Future<void> burst(RateLimitAlgorithm algorithm) => sameAsMemory([check('a', algorithm: algorithm)], _burst);

  /// The test: a cost gets the same decisions as the memory store.
  Future<void> cost(RateLimitAlgorithm algorithm) =>
      sameAsMemory([check('a', limit: 5, cost: 2, algorithm: algorithm)], _burst);

  /// The test: if one policy limits the request, no policy counts it.
  Future<void> oneLimitsAll(RateLimitAlgorithm algorithm) async {
    final memory = InMemoryRateLimitStore();
    final wide = check('wide', limit: 10, algorithm: algorithm);
    final checks = [wide, check('narrow', limit: 1, algorithm: algorithm)];
    await sameAsMemory(checks, const [Duration.zero, Duration(seconds: 1), Duration(seconds: 2)], memory: memory);
    final after = _start.add(const Duration(seconds: 3));
    final alone = await store.consume([wide], now: after);
    expect(
      alone,
      isA<Pass<RateLimitDecision>>().having(
        (pass) => pass.value.states.single.remaining,
        'the remaining count',
        greaterThanOrEqualTo(8),
      ),
      reason: 'only the first request and this request count, of 10',
    );
    expect(_describe(alone), _describe(await memory.consume([wide], now: after)));
  }

  /// The test: a calendar window and a cost get the same decisions as the memory store.
  Future<void> calendarWindow() => sameAsMemory(
    [check('day', limit: 5, cost: 2, every: .day)],
    [.zero, const Duration(hours: 1), const Duration(hours: 2), const Duration(hours: 14)],
  );

  /// The test: requests at the same time never pass more than the limit.
  Future<void> sameTimeStaysInLimit() async {
    final checks = [check('a', limit: 5, algorithm: .fixedWindow)];
    final results = await Future.wait([for (var i = 0; i < 20; i++) store.consume(checks, now: _start)]);
    expect(results.whereType<Fail<RateLimitDecision>>(), isEmpty);
    expect(results.where((result) => result.valueOrNull is Allowed), hasLength(5));
  }
}

/// A decision as text, so that the suite can compare two stores.
String _describe(Checked<RateLimitDecision> result) => switch (result) {
  Pass(value: Allowed(:final states)) => 'allowed ${[for (final s in states) '${s.remaining}/${s.resetIn}']}',
  Pass(value: Limited(:final states, :final policy, :final retryAfter)) =>
    'limited $policy $retryAfter ${[for (final s in states) s.remaining]}',
  Fail(:final issues) => 'fail $issues',
};

/// An [InMemoryRateLimitStore], for [runRateLimitStoreConformance].
final class InMemoryRateLimitStoreUnderTest implements RateLimitStoreUnderTest {
  @override
  final InMemoryRateLimitStore store = InMemoryRateLimitStore();

  @override
  Future<void> close() async {}
}
