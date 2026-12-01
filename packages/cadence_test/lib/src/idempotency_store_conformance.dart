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

    final suite = _IdempotencySuite(() => underTest);
    _claimTests(suite);
    _endTests(suite);
  });
}

/// The tests of the claims: `Fresh`, `InProgress`, `KeyReused`, `Replay` and the scope.
void _claimTests(_IdempotencySuite suite) {
  test('a new key is Fresh', () => suite.newKeyIsFresh());
  test('the same key and fingerprint during the lease is InProgress', () => suite.sameKeyIsInProgress());
  test(
    'a different fingerprint is KeyReused, for a claimed key and for a completed key',
    () => suite.differentFingerprintIsKeyReused(),
  );
  test(
    'after complete, the same fingerprint is a Replay with the status, the headers, the Data and the contract',
    () => suite.completedKeyIsReplay(),
  );
  test('the subject, the endpoint and the key are each part of the scope', () => suite.eachPartIsInScope());
}

/// The tests of the end of a claim: `release`, the end of the lease, and the end of the retention.
void _endTests(_IdempotencySuite suite) {
  test('after release of a claim, the key is Fresh, also with a different fingerprint', () => suite.releaseFreesKey());
  test('release of a key that is not there passes', () => suite.releaseOfMissingKeyPasses());
  test('when the lease ends, another request can claim the key', () => suite.leaseEndFreesKey());
  test('a completed key stays after the lease, and ends with its retention', () => suite.retentionEndsReplay());
}

/// The key of the claims of the suite.
const _key = IdempotencyScopedKey(subject: 'usr_1', endpoint: 'CreateRefund', key: 'k1-0123456789abcdef');

/// The lease of each claim in the suite.
const _lease = Duration(minutes: 1);

/// The retention of each completed key in the suite.
const _retention = Duration(hours: 24);

/// The keys that differ from [_key] in one part of the scope: the subject, the endpoint or the key.
const _otherKeys = [
  IdempotencyScopedKey(subject: 'usr_2', endpoint: 'CreateRefund', key: 'k1-0123456789abcdef'),
  IdempotencyScopedKey(subject: 'usr_1', endpoint: 'CreateOrder', key: 'k1-0123456789abcdef'),
  IdempotencyScopedKey(subject: 'usr_1', endpoint: 'CreateRefund', key: 'k2-0123456789abcdef'),
];

/// The steps and the tests of [runIdempotencyStoreConformance]. Each test gets the store of the current test.
final class _IdempotencySuite {
  _IdempotencySuite(this._underTest);

  final IdempotencyStoreUnderTest Function() _underTest;

  /// The store and its clock of the current test.
  IdempotencyStoreUnderTest get underTest => _underTest();

  /// The response that a completed key stores.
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

  /// Claims the key [of] with the [fingerprint], and gives the claim.
  Future<IdempotencyClaim> claim({IdempotencyScopedKey of = _key, String fingerprint = 'f1'}) async =>
      switch (await underTest.store.claim(of, fingerprint, lease: _lease)) {
        Pass(:final value) => value,
        Fail(:final issues) => fail('claim failed: $issues'),
      };

  /// Completes the key with the [response], and expects a `Pass`.
  Future<void> complete() async =>
      expect(await underTest.store.complete(_key, response, retention: _retention), isA<Pass<void>>());

  /// The test: a new key is Fresh.
  Future<void> newKeyIsFresh() async => expect(await claim(), isA<Fresh>());

  /// The test: the same key and fingerprint during the lease is InProgress.
  Future<void> sameKeyIsInProgress() async {
    await claim();
    expect(await claim(), isA<InProgress>());
  }

  /// The test: a different fingerprint is KeyReused, for a claimed key and for a completed key.
  Future<void> differentFingerprintIsKeyReused() async {
    await claim();
    expect(await claim(fingerprint: 'f2'), isA<KeyReused>());
    await complete();
    expect(await claim(fingerprint: 'f2'), isA<KeyReused>());
  }

  /// The test: after complete, the same fingerprint is a Replay with the status, the headers, the Data and the
  /// contract.
  Future<void> completedKeyIsReplay() async {
    await claim();
    await complete();
    final replay = await claim();
    expect(replay, isA<Replay>());
    final stored = (replay as Replay).response;
    expect(stored.status, response.status);
    expect(stored.headers.toMap(), response.headers.toMap());
    expect(Data.equals(stored.data, response.data), isTrue, reason: 'the Data is ${Data.debug(stored.data)}');
    expect(stored.contract, response.contract);
  }

  /// The test: the subject, the endpoint and the key are each part of the scope.
  Future<void> eachPartIsInScope() async {
    await claim();
    for (final other in _otherKeys) {
      expect(await claim(of: other), isA<Fresh>(), reason: '$other');
    }
  }

  /// The test: after release of a claim, the key is Fresh, also with a different fingerprint.
  Future<void> releaseFreesKey() async {
    await claim();
    expect(await underTest.store.release(_key), isA<Pass<void>>());
    expect(await claim(fingerprint: 'f2'), isA<Fresh>());
  }

  /// The test: release of a key that is not there passes.
  Future<void> releaseOfMissingKeyPasses() async => expect(await underTest.store.release(_key), isA<Pass<void>>());

  /// The test: when the lease ends, another request can claim the key.
  Future<void> leaseEndFreesKey() async {
    await claim();
    underTest.advance(_lease + const Duration(seconds: 1));
    expect(await claim(fingerprint: 'f2'), isA<Fresh>());
  }

  /// The test: a completed key stays after the lease, and ends with its retention.
  Future<void> retentionEndsReplay() async {
    await claim();
    await complete();
    underTest.advance(_lease + const Duration(seconds: 1));
    expect(await claim(), isA<Replay>());
    underTest.advance(_retention);
    expect(await claim(), isA<Fresh>());
  }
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
