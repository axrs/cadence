/// Tests the transactions of `MemoryDatabase`: the commit, the rollback, the isolation and the concurrent updates.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

import 'support/a_product.dart';

/// The id of the product of the database at the start of each test.
const _lamp = ProductId('prd_1');

/// A new published desk with the [sku].
NewProduct _desk({String sku = 'DESK-01'}) => NewProduct(
  sku: Sku(sku),
  name: 'Standing desk',
  description: null,
  price: const Money.minor(34900, 'EUR'),
  supplierId: const SupplierId('4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c'),
  status: .published,
);

/// The [product] with the [name].
Product _renamed(Product product, String name) => Product(
  id: product.id,
  sku: product.sku,
  name: name,
  description: product.description,
  price: product.price,
  costPrice: product.costPrice,
  supplierId: product.supplierId,
  status: product.status,
  images: product.images,
  version: product.version,
  createdAt: product.createdAt,
  updatedAt: product.updatedAt,
);

/// The work of a new request on [database], with the stores of `ShopDeps.bound`.
Future<Work<ShopDeps>> _begin(MemoryDatabase database) async => (await shopWork.begin(
  ShopRoot(
    database: database,
    events: LogEventBus(write: (_) {}),
  ),
  requestId: 'req_1',
)).valueOrNull!;

/// The product [id] as the committed rows have it.
Future<Product?> _committed(MemoryDatabase database, ProductId id) async =>
    (await database.products.findById(id)).valueOrNull;

void main() {
  late MemoryDatabase database;

  setUp(() => database = MemoryDatabase(products: [aProduct(version: 1)]));

  test('a commit applies the writes of the transaction', () async {
    final work = await _begin(database);
    final created = (await work.dependencies.products.create(_desk())).valueOrNull!;
    expect(await _committed(database, created.id), isNull, reason: 'the write is not visible before the commit');
    expect(await work.commit(), isPass());
    expect((await _committed(database, created.id))?.name, 'Standing desk');
  });

  test('a new product never gets the id of a deleted product', () async {
    final first = await _begin(database);
    final desk = (await first.dependencies.products.create(_desk())).valueOrNull!;
    expect(await first.commit(), isPass());
    final second = await _begin(database);
    expect(await second.dependencies.products.delete(desk), isPass());
    expect(await second.commit(), isPass());
    final third = await _begin(database);
    final next = (await third.dependencies.products.create(_desk(sku: 'DESK-02'))).valueOrNull!;
    expect(next.id, isNot(desk.id));
  });

  test('a rollback drops the writes, and no change stays', () async {
    final work = await _begin(database);
    final lamp = (await work.dependencies.products.findById(_lamp)).valueOrNull!;
    expect(await work.dependencies.products.delete(lamp), isPass());
    expect(await work.dependencies.products.create(_desk()), isPass());
    expect(await work.rollback(), isPass());
    expect((await _committed(database, _lamp))?.version, 1);
    expect((await database.products.search(const ProductSearch())).valueOrNull!.map((p) => p.sku.value), [
      'LAMP-01',
    ]);
  });

  test('a transaction does not see a commit that comes after its begin', () async {
    final first = await _begin(database);
    final second = await _begin(database);
    await second.dependencies.products.create(_desk());
    expect(await second.commit(), isPass());
    expect((await first.dependencies.products.search(const ProductSearch())).valueOrNull, hasLength(1));
  });

  test('if an other transaction changed the same row first, the commit is a concurrent update', () async {
    final first = await _begin(database);
    final second = await _begin(database);
    final lamp = (await first.dependencies.products.findById(_lamp)).valueOrNull!;
    await first.dependencies.products.update(_renamed(lamp, 'Red lamp'));
    await second.dependencies.products.update(_renamed(lamp, 'Blue lamp'));
    expect(await first.commit(), isPass());
    expect(await second.commit(), isFail(hasIssue(code: 'cadence.conflict', params: {'reason': 'concurrent_update'})));
    expect((await _committed(database, _lamp))?.name, 'Red lamp');
  });

  test('two transactions that change different rows both commit', () async {
    final first = await _begin(database);
    final second = await _begin(database);
    final lamp = (await first.dependencies.products.findById(_lamp)).valueOrNull!;
    await first.dependencies.products.update(_renamed(lamp, 'Red lamp'));
    await second.dependencies.products.create(_desk());
    expect(await first.commit(), isPass());
    expect(await second.commit(), isPass());
  });

  test('two transactions that add the same SKU are a concurrent update for the second commit', () async {
    final first = await _begin(database);
    final second = await _begin(database);
    await first.dependencies.products.create(_desk());
    await second.dependencies.products.create(_desk());
    expect(await first.commit(), isPass());
    expect(await second.commit(), isFail(hasIssue(code: 'cadence.conflict')));
  });

  test('after the commit, a store of the work refuses each call', () async {
    final work = await _begin(database);
    final products = work.dependencies.products;
    await work.commit();
    expect(await products.findById(_lamp), isFail(hasIssue(kind: isA<WorkClosed>())));
    expect(await products.create(_desk()), isFail(hasIssue(kind: isA<WorkClosed>())));
  });

  group('WorkOptions', () {
    late MkClock clock;

    setUp(() {
      clock = MkClock(DateTime.utc(2026, 12, 7, 10));
      database = MemoryDatabase(products: [aProduct(version: 1)], now: clock.now);
    });

    Future<Work<ShopDeps>> begin(WorkOptions options) async => (await shopWork.begin(
      ShopRoot(
        database: database,
        events: LogEventBus(write: (_) {}),
      ),
      requestId: 'req_1',
      options: options,
    )).valueOrNull!;

    test('a read-only transaction reads, and refuses each write with Unexpected', () async {
      final work = await begin(const WorkOptions(readOnly: true));
      final lamp = (await work.dependencies.products.findById(_lamp)).valueOrNull!;
      expect(await work.dependencies.products.search(const ProductSearch()), isPass());
      expect(await work.dependencies.products.create(_desk()), isFail(hasIssue(kind: isA<Unexpected>())));
      expect(
        await work.dependencies.products.update(_renamed(lamp, 'Lamp')),
        isFail(hasIssue(kind: isA<Unexpected>())),
      );
      expect(await work.dependencies.products.delete(lamp), isFail(hasIssue(kind: isA<Unexpected>())));
      expect(
        await work.dependencies.idempotency.claim(
          const IdempotencyScopedKey(subject: 'anonymous', endpoint: 'CreateProduct', key: 'k1-0123456789abcdef'),
          'f1',
          lease: const Duration(minutes: 1),
        ),
        isFail(hasIssue(kind: isA<Unexpected>())),
      );
      expect(await work.commit(), isPass());
    });

    test('after the timeout, the stores refuse each call, and the commit fails with no change', () async {
      final work = await begin(const WorkOptions(timeout: Duration(seconds: 5)));
      expect(await work.dependencies.products.create(_desk()), isPass(), reason: 'the time limit did not end');
      clock.advance(const Duration(seconds: 5));
      expect(await work.dependencies.products.findById(_lamp), isFail(hasIssue(kind: isA<DeadlineExceeded>())));
      expect(await work.commit(), isFail(hasIssue(kind: isA<DeadlineExceeded>())));
      expect(await _committed(database, const ProductId('prd_2')), isNull);
    });

    test('with no options, the transaction can write and has no time limit', () async {
      final work = await begin(const WorkOptions());
      clock.advance(const Duration(days: 1));
      expect(await work.dependencies.products.create(_desk()), isPass());
      expect(await work.commit(), isPass());
    });
  });

  group('Isolation', () {
    Future<Work<ShopDeps>> begin([Isolation isolation = .repeatableRead]) async => (await shopWork.begin(
      ShopRoot(
        database: database,
        events: LogEventBus(write: (_) {}),
      ),
      requestId: 'req_1',
      options: WorkOptions(isolation: isolation),
    )).valueOrNull!;

    Future<Product> lampOf(Work<ShopDeps> work) async =>
        (await work.dependencies.products.findById(_lamp)).valueOrNull!;

    /// An other transaction renames the lamp, and commits.
    Future<void> renameLamp(String name) async {
      final other = await begin();
      expect(await other.dependencies.products.update(_renamed(await lampOf(other), name)), isPass());
      expect(await other.commit(), isPass());
    }

    final concurrentUpdate = isFail(hasIssue(code: 'cadence.conflict', params: {'reason': 'concurrent_update'}));

    test('readCommitted reads each commit, and refuses a written row that changed after the write', () async {
      final work = await begin(.readCommitted);
      await renameLamp('Brass lamp');
      final lamp = await lampOf(work);
      expect(lamp.name, 'Brass lamp', reason: 'the read sees the commit after begin');
      expect(await work.dependencies.products.update(_renamed(lamp, 'Lamp')), isPass());
      expect(await work.commit(), isPass(), reason: 'the row did not change after the read');

      final late = await begin(.readCommitted);
      expect(await late.dependencies.products.update(_renamed(await lampOf(late), 'Old lamp')), isPass());
      await renameLamp('New lamp');
      expect(await late.commit(), concurrentUpdate);
    });

    test('repeatableRead reads the rows at begin, and refuses a written row that changed after begin', () async {
      final work = await begin();
      await renameLamp('Brass lamp');
      final lamp = await lampOf(work);
      expect(lamp.name, isNot('Brass lamp'), reason: 'the read does not see the commit after begin');
      expect(await work.dependencies.products.update(_renamed(lamp, 'Lamp')), isPass());
      expect(await work.commit(), concurrentUpdate);
    });

    test('repeatableRead allows a write that depends on a row that changed; serializable refuses it', () async {
      for (final (isolation, matcher) in [
        (Isolation.repeatableRead, isPass()),
        (Isolation.serializable, concurrentUpdate),
      ]) {
        database = MemoryDatabase(products: [aProduct(version: 1)]);
        final work = await begin(isolation);
        await lampOf(work);
        expect(await work.dependencies.products.create(_desk()), isPass());
        await renameLamp('Brass lamp');
        expect(await work.commit(), matcher, reason: '$isolation');
      }
    });

    test('serializable refuses a write after a search, if an other commit added a row', () async {
      final work = await begin(.serializable);
      expect(await work.dependencies.products.search(const ProductSearch()), isPass());
      expect(await work.dependencies.products.update(_renamed(await lampOf(work), 'Lamp')), isPass());
      final other = await begin();
      expect(await other.dependencies.products.create(_desk()), isPass());
      expect(await other.commit(), isPass());
      expect(await work.commit(), concurrentUpdate);
    });

    test('serializable commits a transaction that only read', () async {
      final work = await begin(.serializable);
      await lampOf(work);
      await renameLamp('Brass lamp');
      expect(await work.commit(), isPass());
    });
  });
}
