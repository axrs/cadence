/// Tests `SqliteProductStore` on a new SQLite file with the table of `sqlite/migrations`.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:cadence_sqlite/cadence_sqlite.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

/// The products of the tests: the products of `localRoot`, at 2026-12-01 in microseconds.
const kProducts = '''
INSERT INTO products (product_id, sku, name, description, price_minor, cost_minor, currency, supplier_id, status,
  version, created_at, updated_at, images)
VALUES
  ('prd_1', 'LAMP-01', 'Desk lamp', 'A small lamp for a desk.', 1995, 997, 'EUR',
    '4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c', 'published', 1, 1796083200000000, 1796083200000000, '[]'),
  ('prd_2', 'CHAIR-01', 'Oak chair', NULL, 12900, 6450, 'EUR',
    '4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c', 'published', 1, 1796083200000000, 1796083200000000, '[]'),
  ('prd_draft', 'SOFA-01', 'Sofa', NULL, 89900, 44950, 'EUR',
    '4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c', 'draft', 1, 1796083200000000, 1796083200000000, '[]'),
  ('prd_old', 'STOOL-01', 'Stool', NULL, 4500, 2250, 'EUR',
    '4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c', 'discontinued', 1, 1796083200000000, 1796083200000000, '[]');
INSERT INTO product_ids (n) VALUES (2);''';

void main() {
  late Directory dir;
  late SqliteDatabase database;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('shop_sqlite_products_');
    database = (await SqliteDatabase.open('${dir.path}/shop.db')).valueOrNull!;
    await database.writer.script(File('sqlite/migrations/V1__products.sql').readAsStringSync());
    await database.writer.script(kProducts);
  });

  tearDown(() async {
    await database.close();
    await dir.delete(recursive: true);
  });

  /// Runs [body] on a store in a transaction that writes, and commits the transaction.
  Future<T> committed<T>(Future<T> Function(SqliteProductStore store) body) async {
    final tx = (await SqliteTx.begin(
      database,
      const WorkOptions(readOnly: false),
      queueTimeout: const Duration(seconds: 5),
    )).valueOrNull!;
    final result = await body(SqliteProductStore(tx, now: () => DateTime.utc(2026, 12, 9)));
    await tx.commit();
    return result;
  }

  test('create gives the next id of the counter, and a taken SKU gives SkuTaken', () async {
    const desk = NewProduct(
      sku: Sku('DESK-01'),
      name: 'Standing desk',
      description: null,
      price: Money.minor(34900, 'EUR'),
      supplierId: SupplierId('4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c'),
      status: .draft,
    );
    final created = (await committed((s) => s.create(desk))).valueOrNull!;
    expect((created.id.value, created.version, created.createdAt), ('prd_3', 1, DateTime.utc(2026, 12, 9)));
    expect((await committed((s) => s.findById(created.id))).valueOrNull?.sku, const Sku('DESK-01'));
    expect((await committed((s) => s.create(desk))).issuesOrNull?.firstOrNull?.kind, isA<SkuTaken>());
  });

  test('search filters the published products, and sorts them', () async {
    final byPrice = await committed((s) async => (await s.search(const ProductSearch(sort: .priceDown))).valueOrNull);
    expect([for (final p in byPrice ?? const <Product>[]) p.id.value], ['prd_2', 'prd_1']);
    final text = await committed((s) async => (await s.search(const ProductSearch(text: 'DESK'))).valueOrNull);
    expect([for (final p in text ?? const <Product>[]) p.id.value], ['prd_1']);
    final cheap = await committed(
      (s) async => (await s.search(const ProductSearch(maxPrice: Money.minor(2000, 'EUR')))).valueOrNull,
    );
    expect([for (final p in cheap ?? const <Product>[]) p.id.value], ['prd_1']);
    final percent = await committed((s) async => (await s.search(const ProductSearch(text: '%'))).valueOrNull);
    expect(percent, isEmpty);
  });

  test('update gives the next version, and refuses a stale version, a missing product and a taken SKU', () async {
    final lamp = (await committed((s) => s.findById(const ProductId('prd_1')))).valueOrNull!;
    final updated = (await committed((s) => s.update(lamp))).valueOrNull;
    expect((updated?.version, updated?.updatedAt), (2, DateTime.utc(2026, 12, 9)));
    expect((await committed((s) => s.update(lamp))).issuesOrNull?.firstOrNull?.kind, isA<PreconditionFailed>());
    final chair = (await committed((s) => s.findById(const ProductId('prd_2')))).valueOrNull!;
    final renamed = Product(
      id: chair.id,
      sku: const Sku('LAMP-01'),
      name: chair.name,
      description: chair.description,
      price: chair.price,
      costPrice: chair.costPrice,
      supplierId: chair.supplierId,
      status: chair.status,
      images: chair.images,
      version: chair.version,
      createdAt: chair.createdAt,
      updatedAt: chair.updatedAt,
    );
    expect((await committed((s) => s.update(renamed))).issuesOrNull?.firstOrNull?.kind, isA<SkuTaken>());
    expect((await committed((s) => s.delete(chair))).isPass, isTrue);
    expect((await committed((s) => s.update(chair))).issuesOrNull?.firstOrNull?.kind, isA<NotFound>());
  });

  test('list pages the published products in the same order as the memory store', () async {
    const request = PageRequest<ListSort>(limit: 1, sort: [SortKey(ListSort.name)]);
    final first = (await committed((s) => s.list(request, const ProductFilter()))).valueOrNull!;
    expect([for (final p in first.items) p.id.value], ['prd_1']);
    final all = (await committed((s) => s.all())).valueOrNull!;
    final memory = listInMemory(all, request, const ProductFilter()).valueOrNull!;
    expect(first.next, memory.next);
  });

  test('a bad row gives a ContractViolation', () async {
    await database.writer.execute("UPDATE products SET status = 'lost' WHERE product_id = 'prd_1'");
    final read = await committed((s) => s.findById(const ProductId('prd_1')));
    expect(read.issuesOrNull?.firstOrNull?.kind, isA<ContractViolation>());
  });

  test('the store with no work runs each call in a transaction of its own', () async {
    final unbound = SqliteProductStore.unbound(database);
    expect((await unbound.findIdBySku(const Sku('CHAIR-01'))).valueOrNull, const ProductId('prd_2'));
    expect((await unbound.all()).valueOrNull, hasLength(4));
  });
}
