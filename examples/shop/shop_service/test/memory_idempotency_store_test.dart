/// Tests `MemoryIdempotencyStore` in the transactions of a `MemoryDatabase`: the locks of the keys, the commit and the
/// rollback.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

/// A [MemoryIdempotencyStore] in one transaction of a new database, with an [MkClock].
final class _MemoryUnderTest implements IdempotencyStoreUnderTest {
  _MemoryUnderTest() : this._(MkClock(DateTime.utc(2026, 12, 7)));

  _MemoryUnderTest._(this._clock) : store = MemoryDatabase(now: _clock.now).begin().idempotency();

  final MkClock _clock;

  @override
  final IdempotencyStore store;

  @override
  void advance(Duration duration) => _clock.advance(duration);

  @override
  Future<void> close() async {}
}

/// The key of each claim.
const _key = IdempotencyScopedKey(subject: 'cli_1', endpoint: 'CreateProduct', key: 'k1-0123456789abcdef');

/// The lease of each claim.
const _lease = Duration(minutes: 1);

/// A product that a transaction adds with its claim.
const _desk = NewProduct(
  sku: Sku('DESK-01'),
  name: 'Standing desk',
  description: null,
  price: Money.minor(34900, 'EUR'),
  supplierId: SupplierId('4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c'),
  status: ProductStatus.published,
);

/// The response that a completion keeps with the key.
const _response = StoredResponse(status: 201, data: {'id': 'prd_4'}, contract: 'OutgoingProduct');

void main() {
  runIdempotencyStoreConformance('MemoryIdempotencyStore', () async => _MemoryUnderTest());

  group('MemoryIdempotencyStore in transactions', () {
    late MkClock clock;
    late MemoryDatabase database;

    setUp(() {
      clock = MkClock(DateTime.utc(2026, 12, 7));
      database = MemoryDatabase(now: clock.now);
    });

    Future<IdempotencyClaim?> claim(MemoryTransaction transaction, {String fingerprint = 'f1'}) async =>
        (await transaction.idempotency().claim(_key, fingerprint, lease: _lease)).valueOrNull;

    Future<void> complete(MemoryTransaction transaction) async => expect(
      await transaction.idempotency().complete(_key, _response, retention: const Duration(hours: 24)),
      isPass(),
    );

    test('a claim locks the key: an other transaction gets InProgress, or KeyReused for an other request', () async {
      final first = database.begin();
      expect(await claim(first), isA<Fresh>());
      final second = database.begin();
      expect(await claim(second), isA<InProgress>());
      expect(await claim(second, fingerprint: 'f2'), isA<KeyReused>());
    });

    test('the commit makes the completion visible, and a new transaction gets the Replay', () async {
      final first = database.begin();
      await claim(first);
      await complete(first);
      expect(await first.commit(), isPass());
      final replay = await claim(database.begin());
      expect(replay, isA<Replay>());
      expect((replay! as Replay).response.contract, 'OutgoingProduct');
    });

    test('a rollback drops the claim and its lock, and a release after it has no effect', () async {
      final first = database.begin();
      await claim(first);
      expect(first.rollback(), isPass());
      expect(await first.idempotency().release(_key), isPass());
      expect(await claim(database.begin(), fingerprint: 'f2'), isA<Fresh>());
    });

    test('a failed commit also ends the lock, and drops the claim', () async {
      final root = ShopRoot(
        database: database,
        events: LogEventBus(write: (_) {}),
      );
      final first = (await shopWork.begin(root, requestId: 'req_1')).valueOrNull!;
      final second = (await shopWork.begin(root, requestId: 'req_2')).valueOrNull!;
      expect((await first.dependencies.idempotency.claim(_key, 'f1', lease: _lease)).valueOrNull, isA<Fresh>());
      expect(await first.dependencies.products.create(_desk), isPass());
      expect(await second.dependencies.products.create(_desk), isPass());
      expect(await second.commit(), isPass());
      expect(await first.commit(), isFail(), reason: 'both transactions wrote the product prd_1');
      expect(await claim(database.begin()), isA<Fresh>());
    });

    test('if two transactions claim the key, the second commit is a concurrent update', () async {
      final first = database.begin();
      final second = database.begin();
      await claim(first);
      await complete(first);
      clock.advance(_lease + const Duration(seconds: 1));
      expect(await claim(second), isA<Fresh>(), reason: 'the lock of the first transaction ended with the lease');
      await complete(second);
      expect(await second.commit(), isPass());
      expect(
        await first.commit(),
        isFail(hasIssue(code: 'cadence.conflict', params: {'reason': 'concurrent_update'})),
      );
    });

    test('a closed work refuses a claim, and accepts a release', () async {
      final work = (await shopWork.begin(
        ShopRoot(
          database: database,
          events: LogEventBus(write: (_) {}),
        ),
        requestId: 'req_1',
      )).valueOrNull!;
      expect(await work.rollback(), isPass());
      final store = work.dependencies.idempotency;
      expect(await store.claim(_key, 'f1', lease: _lease), isFail());
      expect(await store.release(_key), isPass());
    });
  });
}
