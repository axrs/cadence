/// The conformance suite of the rate-limit stores.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart';
import 'package:test_api/scaffolding.dart' show group, test, setUp, tearDown;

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
void runRateLimitStoreConformance(String name, Future<RateLimitStoreUnderTest> Function() build) {
  group('$name rate-limit store conformance', () {
    late RateLimitStoreUnderTest underTest;

    setUp(() async => underTest = await build());
    tearDown(() => underTest.close());

    final start = DateTime.utc(2026, 12, 9, 10, 0, 7);

    RateLimitCheck check(
      String policy, {
      int limit = 3,
      Duration per = const Duration(minutes: 1),
      CalendarWindow? every,
      int cost = 1,
      RateLimitAlgorithm algorithm = RateLimitAlgorithm.slidingWindow,
    }) => RateLimitCheck(
      policy: policy,
      bucket: '$policy|per-ip|203.0.113.7',
      limit: limit,
      per: every == null ? per : null,
      every: every,
      cost: cost,
      algorithm: algorithm,
    );

    /// Sends the [checks] at each of the [times] to the store and to an `InMemoryRateLimitStore`.
    Future<void> sameAsMemory(
      List<RateLimitCheck> checks,
      List<Duration> times, {
      InMemoryRateLimitStore? memory,
    }) async {
      final expected = memory ?? InMemoryRateLimitStore();
      for (final at in times) {
        final now = start.add(at);
        final decision = _describe(await expected.consume(checks, now: now));
        expect(_describe(await underTest.store.consume(checks, now: now)), decision, reason: 'at $at');
      }
    }

    final burst = [
      for (var i = 0; i < 5; i++) Duration(seconds: i),
      const Duration(seconds: 40),
      const Duration(seconds: 70),
      const Duration(seconds: 75),
      const Duration(minutes: 3),
    ];

    for (final algorithm in RateLimitAlgorithm.values) {
      group(algorithm.name, () {
        test('a burst gets the same decisions as the memory store', () async {
          await sameAsMemory([check('a', algorithm: algorithm)], burst);
        });

        test('a cost gets the same decisions as the memory store', () async {
          await sameAsMemory([check('a', limit: 5, cost: 2, algorithm: algorithm)], burst);
        });

        test('if one policy limits the request, no policy counts it', () async {
          final memory = InMemoryRateLimitStore();
          final wide = check('wide', limit: 10, algorithm: algorithm);
          final checks = [wide, check('narrow', limit: 1, algorithm: algorithm)];
          final times = [Duration.zero, const Duration(seconds: 1), const Duration(seconds: 2)];
          await sameAsMemory(checks, times, memory: memory);
          const after = Duration(seconds: 3);
          final alone = await underTest.store.consume([wide], now: start.add(after));
          expect(
            alone,
            isA<Pass<RateLimitDecision>>().having(
              (pass) => pass.value.states.single.remaining,
              'the remaining count',
              greaterThanOrEqualTo(8),
            ),
            reason: 'only the first request and this request count, of 10',
          );
          expect(_describe(alone), _describe(await memory.consume([wide], now: start.add(after))));
        });
      });
    }

    test('a calendar window and a cost get the same decisions as the memory store', () async {
      await sameAsMemory(
        [check('day', limit: 5, cost: 2, every: CalendarWindow.day)],
        [Duration.zero, const Duration(hours: 1), const Duration(hours: 2), const Duration(hours: 14)],
      );
    });

    test('requests at the same time never pass more than the limit', () async {
      final checks = [check('a', limit: 5, algorithm: RateLimitAlgorithm.fixedWindow)];
      final results = await Future.wait([for (var i = 0; i < 20; i++) underTest.store.consume(checks, now: start)]);
      expect(results.whereType<Fail<RateLimitDecision>>(), isEmpty);
      expect(results.where((result) => result.valueOrNull is Allowed), hasLength(5));
    });
  });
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
