/// Tests the shop on a real Postgres database: the files of `migrations` and `dev_data`, and the suites of
/// CreateProduct and CreateRefund.
///
/// The tests start Postgres in a container. If the machine has no container runtime, the tests are skipped.
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:cadence_sql/cadence_sql.dart';
import 'package:cadence_sql/testing.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:postgres/postgres.dart' show Sql;
import 'package:shop_contracts/shop_contracts.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

import 'support/a_product.dart';
import 'support/create_product_suite.dart';
import 'support/create_refund_suite.dart';
import 'support/shop_app.dart';

/// Gives the statements of the SQL file at [path], with no comments. A statement ends with a `;` at the end of a line.
List<String> statementsOf(String path) {
  final text = File(path).readAsLinesSync().where((line) => !line.startsWith('--')).join('\n');
  return [
    for (final statement in text.split(RegExp(r';$', multiLine: true)))
      if (statement.trim().isNotEmpty) statement.trim(),
  ];
}

/// Runs each statement of the SQL files at [paths] on [pool], in sequence, as Flyway does.
Future<void> applySqlFiles(PgPool pool, Iterable<String> paths) async {
  for (final path in paths) {
    for (final statement in statementsOf(path)) {
      await pool.pool.execute(statement);
    }
  }
}

/// The files of `migrations`, in the sequence of their versions.
List<String> migrationFiles() => [
  for (final file in Directory('migrations').listSync()) file.path.replaceAll(r'\', '/'),
]..sort((a, b) => _versionOf(a).compareTo(_versionOf(b)));

/// Gives the version of the migration file at [path], for example 2 for `migrations/V2__orders.sql`.
int _versionOf(String path) => int.parse(RegExp(r'/V(\d+)__').firstMatch(path)![1]!);

/// The id of the active supplier of the seed.
const supplierId = '4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c';

/// A valid body of `CreateProduct`: a draft desk with the [sku].
Map<String, Object?> desk([String sku = 'DESK-01']) => {
  'sku': sku,
  'name': 'Standing desk',
  'price': {'amount': '349.00', 'currency': 'EUR'},
  'supplierId': supplierId,
  'status': 'draft',
};

/// The shop on the Postgres database of the test.
final class PgShopUnderTest implements ShopUnderTest {
  /// Makes the shop on the pool of the [root].
  PgShopUnderTest(this.root);

  @override
  final ShopRoot root;

  @override
  Future<List<(String, String)>> outbox() async => [
    for (final row in await root.pool!.pool.execute('SELECT type, status FROM cadence_outbox ORDER BY recorded_at'))
      (row[0]! as String, row[1]! as String),
  ];

  @override
  Future<int> productsWithSku(String sku) async =>
      (await root.pool!.pool.execute(
            Sql.named('SELECT count(*) FROM products WHERE sku = @sku'),
            parameters: {
              'sku': sku,
            },
          )).single.single!
          as int;
}

/// The shop on the Postgres database of the test, with a clock of its own.
final class PgRefundShopUnderTest extends PgShopUnderTest implements RefundShopUnderTest {
  /// Makes the shop on the pool of the [root], with the [clock].
  PgRefundShopUnderTest(ShopRoot root, this.clock)
    : super(ShopRoot.postgres(pool: root.pool!, events: root.events, clock: clock));

  @override
  final MkClock clock;

  @override
  Future<int> orderVersion(String orderId) async =>
      (await root.pool!.pool.execute(
            Sql.named("SELECT version FROM orders WHERE order_id = @id AND shop_id = 'shp_1'"),
            parameters: {'id': orderId},
          )).single.single!
          as int;

  @override
  Future<int> refundCount() async =>
      (await root.pool!.pool.execute('SELECT count(*) FROM refunds')).single.single! as int;
}

void main() {
  group('on Postgres', skip: skipWithoutRuntime, () {
    late PostgresContainer container;
    late ShopRoot root;
    late App<ShopRoot, ShopDeps> app;

    PgPool pool() => root.pool!;

    setUpAll(() async {
      container = await PostgresContainer.start();
      final setup = PgPool.endpoint(container.endpoint, maxConnections: 1, sslMode: .disable);
      await applySqlFiles(setup, migrationFiles());
      await setup.close();
      root = (await postgresRoot(container.url, clock: MkClock(DateTime.utc(2026, 12, 8)))).valueOrNull!;
      app = buildShopApp(
        root,
        auth: staffAuthenticator(),
        observability: Observability(logs: LogPolicy.json(write: (_) {})),
      ).valueOrNull!;
    });
    tearDownAll(() async {
      await root.pool?.close();
      await container.stop();
    });
    setUp(() async {
      await pool().pool.execute('TRUNCATE products, refunds, orders, cadence_idempotency, cadence_outbox');
      await applySqlFiles(pool(), ['dev_data/R__seed.sql']);
      await pool().pool.execute('ALTER SEQUENCE refund_ids RESTART');
    });

    Future<MkResponse> send(MkRequest request) async {
      final handled = await app.handle(request.toRaw(codecs: app.codecs).valueOrNull!);
      await handled.afterResponse?.call();
      return MkResponse.read(handled, codecs: app.codecs);
    }

    Future<List<List<Object?>>> rows(String sql) async => [
      for (final row in await pool().pool.execute(sql)) [...row],
    ];

    test('dev_data gives the products and the orders of localRoot, and a second run changes nothing', () async {
      await applySqlFiles(pool(), ['dev_data/R__seed.sql']);
      final products = await rows(
        'SELECT product_id, sku, name, description, price_minor, cost_minor, currency, supplier_id, status, version, '
        'created_at, updated_at, images FROM products ORDER BY product_id',
      );
      final expected = [...seedProducts]..sort((a, b) => a.id.value.compareTo(b.id.value));
      expect(products, [for (final product in expected) PgProductStore.parametersOf(product).values.toList()]);
      final orders = await rows(
        'SELECT order_id, shop_id, placed_by, status, paid_at, currency, version, refunded_minor, chargeback, lines '
        'FROM orders ORDER BY order_id',
      );
      expect(orders, [for (final order in seedOrders) orderRow(order).values.toList()]);
      expect(await rows("SELECT nextval('product_ids')"), [
        [3],
      ]);
    });

    test('a database that is not there gives a Fail, and postgresRoot does not throw', () async {
      final root = await postgresRoot('postgresql://postgres:cadence@127.0.0.1:1/none?sslmode=disable');
      expect(root.issuesOrNull!.single.kind, isA<Unavailable>());
    });

    test('GetProduct reads the seed: 200, 404 for a draft and 410 for a discontinued product', () async {
      final lamp = await send(MkRequest.get('/products/prd_1'));
      expect(lamp, allOf(hasStatus(200), hasHeader('etag', ['"prd_1.1"'])));
      expect((lamp.data! as Map<String, Object?>)['name'], 'Desk lamp');
      expect(await send(MkRequest.get('/products/prd_draft')), hasStatus(404));
      expect(await send(MkRequest.get('/products/prd_old')), hasStatus(410));
    });

    test('CreateProduct commits the product, the idempotency key and the outbox entry together', () async {
      final request = MkRequest.post('/products', data: desk()).idempotencyKey('k1-0123456789abcdef');
      final created = await send(request);
      expect(created, allOf(hasStatus(201), hasHeader('location', ['/products/prd_3'])));
      final replay = await send(MkRequest.post('/products', data: desk()).idempotencyKey('k1-0123456789abcdef'));
      expect(replay, allOf(hasStatus(201), hasHeader('idempotent-replayed', ['true'])));
      expect(await rows("SELECT name, version FROM products WHERE product_id = 'prd_3'"), [
        ['Standing desk', 1],
      ]);
      expect(await rows('SELECT endpoint, status FROM cadence_idempotency'), [
        ['CreateProduct', 201],
      ]);
      expect(await rows('SELECT type FROM cadence_outbox'), [
        ['ProductCreated'],
      ]);
    });

    test('a request that fails writes nothing: no product, no key and no outbox entry', () async {
      final taken = await send(
        MkRequest.post('/products', data: desk('LAMP-01')).idempotencyKey('k2-0123456789abcdef'),
      );
      expect(taken, hasStatus(409));
      expect(await rows('SELECT count(*) FROM products'), [
        [4],
      ]);
      expect(await rows('SELECT count(*) FROM cadence_idempotency'), [
        [0],
      ]);
      expect(await rows('SELECT count(*) FROM cadence_outbox'), [
        [0],
      ]);
    });

    test('two concurrent creates of one SKU give one 201 and one 409', () async {
      final results = await Future.wait([
        send(MkRequest.post('/products', data: desk('DESK-07'))),
        send(MkRequest.post('/products', data: desk('DESK-07'))),
      ]);
      expect([for (final res in results) res.status]..sort(), [201, 409]);
      expect(await rows("SELECT count(*) FROM products WHERE sku = 'DESK-07'"), [
        [1],
      ]);
    });

    test('UpdateProduct and DeleteProduct check the version', () async {
      final stale = MkRequest(HttpMethod.delete, '/products/prd_2').header('if-match', '"prd_2.7"');
      expect(await send(stale), hasStatus(412));
      final deleted = await send(MkRequest(HttpMethod.delete, '/products/prd_2').header('if-match', '"prd_2.1"'));
      expect(deleted, hasStatus(204));
      expect(await send(MkRequest.get('/products/prd_2')), hasStatus(404));
    });

    test('ExportProducts reads each product with no work', () async {
      final export = await send(MkRequest.get('/exports/products'));
      expect(export, hasStatus(200));
      final items = (export.data! as Map<String, Object?>)['items']! as List<Object?>;
      expect(
        [for (final item in items) (item! as Map<String, Object?>)['id']],
        [
          'prd_1',
          'prd_2',
          'prd_draft',
          'prd_old',
        ],
      );
    });

    test('ListProducts gives each product one time, while other requests insert products', () async {
      Future<void> insert(Iterable<int> numbers) async {
        for (final n in numbers) {
          final product = aListedProduct(n);
          await pool().pool.execute(PgProductStore.insert, parameters: PgProductStore.parametersOf(product));
        }
      }

      await insert([for (var n = 10; n < 40; n++) n]);
      // The seed has two published products: prd_1 and prd_2.
      final before = {'prd_1', 'prd_2', for (var n = 10; n < 40; n++) 'prd_$n'};
      for (final sort in ['name', '-updatedAt']) {
        final seen = <String>[];
        Future<void> readAll() async {
          String? cursor;
          do {
            var request = MkRequest.get('/catalog').query('limit', 4).query('sort', sort);
            if (cursor != null) request = request.query('cursor', cursor);
            final res = await send(request);
            expect(res, hasStatus(200));
            final body = res.data! as Map<String, Object?>;
            seen.addAll([
              for (final item in body['items']! as List<Object?>) (item! as Map<String, Object?>)['id']! as String,
            ]);
            cursor = (body['page']! as Map<String, Object?>)['next'] as String?;
          } while (cursor != null);
        }

        final first = sort == 'name' ? 100 : 200;
        await Future.wait([
          readAll(),
          insert([for (var n = first; n < first + 20; n++) n]),
        ]);
        expect(seen.toSet(), hasLength(seen.length), reason: '$sort: no product comes two times');
        expect(seen.toSet().containsAll(before), isTrue, reason: '$sort: each product from before is there');
      }
    });

    runCreateProductSuite('Postgres', () async => PgShopUnderTest(root));
    runCreateRefundSuite('Postgres', () async => PgRefundShopUnderTest(root, MkClock(start)));

    group('CreateRefund', () {
      const agent = StaffUser(
        'usr_agent',
        memberships: {'shp_1': Membership(shopId: 'shp_1', role: .supportAgent)},
      );

      Future<MkResponse> refund(int quantity) async {
        final app = buildShopApp(
          root,
          auth: MkAuthenticator<ShopDeps>.as(agent, scopes: {'refunds:write'}),
          observability: Observability(logs: LogPolicy.json(write: (_) {})),
        ).valueOrNull!;
        final request = MkRequest.post(
          '/shops/shp_1/orders/ord_1/refunds',
          data: {
            'scope': {
              'type': 'lines',
              'lines': [
                {'lineId': 'lin_1', 'quantity': quantity},
              ],
            },
            'reason': 'damaged',
          },
        ).idempotencyKey('4f9c2a3e-6b1d-4f0e-9d0a-2f5a7c1e8b11').header('if-match', '"ord_1.1"');
        final handled = await app.handle(request.toRaw(codecs: app.codecs).valueOrNull!);
        await handled.afterResponse?.call();
        return MkResponse.read(handled, codecs: app.codecs);
      }

      test('a 201 commits the order, the refund and the event together', () async {
        final res = await refund(1);
        expect(res, allOf(hasStatus(201), hasHeader('location', ['/shops/shp_1/refunds/rfd_1'])));
        expect(
          await rows(
            "SELECT version, refunded_minor, lines->0->'refunded_quantity' FROM orders WHERE order_id = 'ord_1'",
          ),
          [
            [2, 5000, 1],
          ],
        );
        expect(await rows('SELECT refund_id, total_minor, requested_by FROM refunds'), [
          ['rfd_1', 5000, 'usr_agent'],
        ]);
        expect(await rows('SELECT type, status FROM cadence_outbox'), [
          ['RefundRequested', 'pending'],
        ]);
      });

      test('a 409 writes nothing', () async {
        expect(await refund(4), hasStatus(409));
        expect(await rows("SELECT version FROM orders WHERE order_id = 'ord_1'"), [
          [1],
        ]);
        expect(await rows('SELECT count(*) FROM refunds'), [
          [0],
        ]);
      });
    });

    group('PgProductStore', () {
      Future<PgProductStore> store() async =>
          PgProductStore((await pool().begin(const WorkOptions())).valueOrNull!, now: () => DateTime.utc(2026, 12, 9));

      Future<T> committed<T>(Future<T> Function(PgProductStore store) body) async {
        final products = await store();
        final result = await body(products);
        await products.tx!.commit();
        return result;
      }

      test('search filters the published products, and sorts them', () async {
        final byPrice = await committed(
          (s) async => (await s.search(const ProductSearch(sort: .priceDown))).valueOrNull!,
        );
        expect([for (final p in byPrice) p.id.value], ['prd_2', 'prd_1']);
        final text = await committed((s) async => (await s.search(const ProductSearch(text: 'DESK'))).valueOrNull!);
        expect([for (final p in text) p.id.value], ['prd_1']);
        final cheap = await committed(
          (s) async => (await s.search(const ProductSearch(maxPrice: Money.minor(2000, 'EUR')))).valueOrNull!,
        );
        expect([for (final p in cheap) p.id.value], ['prd_1']);
        final percent = await committed((s) async => (await s.search(const ProductSearch(text: '%'))).valueOrNull!);
        expect(percent, isEmpty);
      });

      test('update gives the next version, and refuses a stale version, a missing product and a taken SKU', () async {
        final lamp = (await committed((s) => s.findById(const ProductId('prd_1')))).valueOrNull!;
        final updated = await committed((s) => s.update(lamp));
        expect((updated.valueOrNull!.version, updated.valueOrNull!.updatedAt), (2, DateTime.utc(2026, 12, 9)));
        expect((await committed((s) => s.update(lamp))).issuesOrNull!.single.kind, isA<PreconditionFailed>());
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
        expect((await committed((s) => s.update(renamed))).issuesOrNull!.single.kind, isA<SkuTaken>());
        await pool().pool.execute("DELETE FROM products WHERE product_id = 'prd_2'");
        expect((await committed((s) => s.update(chair))).issuesOrNull!.single.kind, isA<NotFound>());
      });

      test('a bad row gives a ContractViolation', () async {
        await pool().pool.execute("UPDATE products SET status = 'lost' WHERE product_id = 'prd_1'");
        final read = await committed((s) => s.findById(const ProductId('prd_1')));
        expect(read.issuesOrNull!.single.kind, isA<ContractViolation>());
      });

      test('the store with no work runs each call in a transaction of its own', () async {
        final unbound = PgProductStore.unbound(pool());
        expect((await unbound.findIdBySku(const Sku('CHAIR-01'))).valueOrNull, const ProductId('prd_2'));
        expect((await unbound.all()).valueOrNull, hasLength(4));
      });
    });
  });
}
