import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

const _key = IdempotencyScopedKey(subject: 'usr_1', endpoint: 'CreateRefund', key: 'k1-0123456789abcdef');
const _lease = Duration(seconds: 30);
const _retention = Duration(hours: 24);
const _created = StoredResponse(status: 201, data: {'id': 'ref_1'}, contract: 'OutgoingRefund');

void main() {
  runIdempotencyStoreConformance('FakeIdempotencyStore', () async => FakeIdempotencyStoreUnderTest());

  late MkClock clock;
  late FakeIdempotencyStore store;

  setUp(() {
    clock = MkClock(DateTime.utc(2026, 12, 6));
    store = FakeIdempotencyStore(clock: clock);
  });

  Future<IdempotencyClaim> claim({IdempotencyScopedKey key = _key, String fingerprint = 'f1'}) async =>
      (await store.claim(key, fingerprint, lease: _lease)).valueOrNull!;

  test('the first claim is Fresh, and a second claim during the lease is InProgress', () async {
    expect(await claim(), isA<Fresh>());
    expect(await claim(), isA<InProgress>());
    expect(store.log, ['claim ${_key.key} fresh', 'claim ${_key.key} in_progress']);
  });

  test('release also removes a completion, as a rollback of the transaction of the completion does', () async {
    await claim();
    await store.complete(_key, _created, retention: _retention);
    await store.release(_key);
    expect(await claim(), isA<Fresh>());
  });

  test('complete with no live claim is a Fail', () async {
    expect(await store.complete(_key, _created, retention: _retention), isFail(hasIssue(kind: isA<NotFound>())));
    await claim();
    clock.advance(_lease);
    expect(await store.complete(_key, _created, retention: _retention), isFail());
  });

  test('failNext makes the next call fail, and the store does not change', () async {
    store.failNext(Issues.single(const Unavailable()));
    expect(await store.claim(_key, 'f1', lease: _lease), isFail(hasIssue(kind: isA<Unavailable>())));
    expect(await claim(), isA<Fresh>());
    expect(store.log, ['claim ${_key.key} fresh']);
  });

  test('IdempotencyScopedKey compares the subject, the endpoint and the key', () {
    const same = IdempotencyScopedKey(subject: 'usr_1', endpoint: 'CreateRefund', key: 'k1-0123456789abcdef');
    expect(same, _key);
    expect(same.hashCode, _key.hashCode);
    expect(const IdempotencyScopedKey(subject: 'usr_1', endpoint: 'CreateRefund', key: 'other'), isNot(_key));
  });
}
