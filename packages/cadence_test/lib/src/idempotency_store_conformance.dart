/// The conformance suite of the idempotency stores.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart';
import 'package:test_api/scaffolding.dart' show group, test, setUp, tearDown;

import 'fake_idempotency_store.dart';
import 'mk_clock.dart';

/// A store in a conformance test, with control of its time.
abstract interface class IdempotencyStoreUnderTest {
  /// The store. Each test gets a new, empty store.
  IdempotencyStore get store;

  /// Moves the time of the store forward by [duration], so that a lease or a retention can end.
  void advance(Duration duration);

  /// Removes the data of the store after the test.
  Future<void> close();
}

/// Runs the conformance suite on a store that [build] makes. The suite calls [build] one time for each test.
///
/// Each store must pass the suite. This includes a store with a claim in the transaction of the request (SQL), and
/// a store with a leased claim (DynamoDB, Redis). The suite checks the lifecycle of a key:
///
/// - A new key is `Fresh`. The same key during the lease is `InProgress`. A different fingerprint is `KeyReused`.
/// - After `complete`, the same fingerprint is a `Replay` with the stored response.
/// - After `release`, or the end of a lease or a retention, the key is `Fresh` again.
/// - The subject, the endpoint and the key are each part of the scope.
///
/// ```dart
/// runIdempotencyStoreConformance('FakeIdempotencyStore', () async => FakeIdempotencyStoreUnderTest());
/// ```
void runIdempotencyStoreConformance(String name, Future<IdempotencyStoreUnderTest> Function() build) {
  group('$name idempotency store conformance', () {
    late IdempotencyStoreUnderTest underTest;

    setUp(() async => underTest = await build());
    tearDown(() => underTest.close());

    const key = IdempotencyScopedKey(subject: 'usr_1', endpoint: 'CreateRefund', key: 'k1-0123456789abcdef');
    const lease = Duration(minutes: 1);
    const retention = Duration(hours: 24);
    final response = StoredResponse(
      status: 201,
      headers: const Headers.empty().add('location', '/refunds/ref_1').add('etag', '"ref_1.1"'),
      data: {
        'id': 'ref_1',
        'amount': {'value': '10.50', 'currency': 'EUR'},
        'lines': [1, 2.5, true, null, 'text'],
      },
      contract: 'OutgoingRefund',
    );

    Future<IdempotencyClaim> claim({IdempotencyScopedKey of = key, String fingerprint = 'f1'}) async =>
        switch (await underTest.store.claim(of, fingerprint, lease: lease)) {
          Pass(:final value) => value,
          Fail(:final issues) => fail('claim failed: $issues'),
        };

    Future<void> complete() async =>
        expect(await underTest.store.complete(key, response, retention: retention), isA<Pass<void>>());

    test('a new key is Fresh', () async {
      expect(await claim(), isA<Fresh>());
    });

    test('the same key and fingerprint during the lease is InProgress', () async {
      await claim();
      expect(await claim(), isA<InProgress>());
    });

    test('a different fingerprint is KeyReused, for a claimed key and for a completed key', () async {
      await claim();
      expect(await claim(fingerprint: 'f2'), isA<KeyReused>());
      await complete();
      expect(await claim(fingerprint: 'f2'), isA<KeyReused>());
    });

    test(
      'after complete, the same fingerprint is a Replay with the status, the headers, the Data and the contract',
      () async {
        await claim();
        await complete();
        final replay = await claim();
        expect(replay, isA<Replay>());
        final stored = (replay as Replay).response;
        expect(stored.status, response.status);
        expect(stored.headers.toMap(), response.headers.toMap());
        expect(Data.equals(stored.data, response.data), isTrue, reason: 'the Data is ${Data.debug(stored.data)}');
        expect(stored.contract, response.contract);
      },
    );

    test('the subject, the endpoint and the key are each part of the scope', () async {
      await claim();
      for (final other in const [
        IdempotencyScopedKey(subject: 'usr_2', endpoint: 'CreateRefund', key: 'k1-0123456789abcdef'),
        IdempotencyScopedKey(subject: 'usr_1', endpoint: 'CreateOrder', key: 'k1-0123456789abcdef'),
        IdempotencyScopedKey(subject: 'usr_1', endpoint: 'CreateRefund', key: 'k2-0123456789abcdef'),
      ]) {
        expect(await claim(of: other), isA<Fresh>(), reason: '$other');
      }
    });

    test('after release of a claim, the key is Fresh, also with a different fingerprint', () async {
      await claim();
      expect(await underTest.store.release(key), isA<Pass<void>>());
      expect(await claim(fingerprint: 'f2'), isA<Fresh>());
    });

    test('release of a key that is not there passes', () async {
      expect(await underTest.store.release(key), isA<Pass<void>>());
    });

    test('when the lease ends, another request can claim the key', () async {
      await claim();
      underTest.advance(lease + const Duration(seconds: 1));
      expect(await claim(fingerprint: 'f2'), isA<Fresh>());
    });

    test('a completed key stays after the lease, and ends with its retention', () async {
      await claim();
      await complete();
      underTest.advance(lease + const Duration(seconds: 1));
      expect(await claim(), isA<Replay>());
      underTest.advance(retention);
      expect(await claim(), isA<Fresh>());
    });
  });
}

/// A [FakeIdempotencyStore] with an [MkClock], for [runIdempotencyStoreConformance].
final class FakeIdempotencyStoreUnderTest implements IdempotencyStoreUnderTest {
  /// Makes a new, empty store.
  FakeIdempotencyStoreUnderTest() : this._(MkClock(DateTime.utc(2026, 12, 6)));

  FakeIdempotencyStoreUnderTest._(this._clock) : store = FakeIdempotencyStore(clock: _clock);

  final MkClock _clock;

  @override
  final FakeIdempotencyStore store;

  @override
  void advance(Duration duration) => _clock.advance(duration);

  @override
  Future<void> close() async {}
}
