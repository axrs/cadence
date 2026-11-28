/// Tests the shop on a SQLite file: the files of `sqlite/migrations` and `sqlite/dev_data`, and the suites of
/// CreateProduct and CreateRefund.
///
/// Each test gets a new file. The tests need no container.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

import 'support/create_product_suite.dart';
import 'support/create_refund_suite.dart';
import 'support/shop_app.dart';

/// The files of the tests.
abstract final class SqliteTest {
  /// The folder of the tables.
  static const migrations = 'sqlite/migrations';

  /// The products and the orders of the dev database.
  static const seed = 'sqlite/dev_data/R__seed.sql';
}

/// The shop on a SQLite file of the test.
final class SqliteShopUnderTest implements ShopUnderTest {
  /// Makes the shop on the database of the [root].
  const SqliteShopUnderTest(this.root);

  @override
  final ShopRoot root;

  /// Gives the rows of the query [sql] on a read connection.
  Future<List<Map<String, Object?>>> rows(String sql, [List<Object?> params = const []]) async =>
      (await root.sqlite!.read(sql, parameters: params)).valueOrNull?.rows ?? const [];

  @override
  Future<List<(String, String)>> outbox() async => [
    for (final row in await rows('SELECT type, status FROM cadence_outbox ORDER BY recorded_at'))
      (row['type']! as String, row['status']! as String),
  ];

  @override
  Future<int> productsWithSku(String sku) async =>
      (await rows('SELECT count(*) AS n FROM products WHERE sku = ?', [sku])).firstOrNull?['n'] as int? ?? 0;
}

/// The shop on a SQLite file of the test, with a clock of its own.
final class SqliteRefundShopUnderTest extends SqliteShopUnderTest implements RefundShopUnderTest {
  /// Makes the shop on the database of the [root], with the [clock].
  SqliteRefundShopUnderTest(ShopRoot root, this.clock)
    : super(ShopRoot.sqlite(sqlite: root.sqlite!, events: root.events, clock: clock));

  @override
  final MkClock clock;

  @override
  Future<int> orderVersion(String orderId) async =>
      (await rows("SELECT version FROM orders WHERE order_id = ? AND shop_id = 'shp_1'", [
            orderId,
          ])).firstOrNull?['version']
          as int? ??
      0;

  @override
  Future<int> refundCount() async => (await rows('SELECT count(*) AS n FROM refunds')).firstOrNull?['n'] as int? ?? 0;
}

void main() {
  final opened = <(Directory, ShopRoot)>[];

  /// Makes a new SQLite file with the tables and the seed, and gives a root on it.
  Future<ShopRoot> newRoot() async {
    final dir = await Directory.systemTemp.createTemp('shop_sqlite_');
    final root = (await sqliteRoot(
      '${dir.path}/shop.db',
      clock: MkClock(DateTime.utc(2026, 12, 8)),
      log: printOnFailure,
    )).valueOrNull!;
    opened.add((dir, root));
    final files = Directory(SqliteTest.migrations).listSync().map((file) => file.path).toList()..sort();
    for (final path in [...files, SqliteTest.seed]) {
      await root.sqlite!.writer.script(File(path).readAsStringSync());
    }
    return root;
  }

  tearDown(() async {
    for (final (dir, root) in opened) {
      await root.sqlite?.close();
      await dir.delete(recursive: true);
    }
    opened.clear();
  });

  group('on SQLite', () {
    late SqliteShopUnderTest shop;
    late App<ShopRoot, ShopDeps> app;

    setUp(() async {
      shop = SqliteShopUnderTest(await newRoot());
      app = buildShopApp(
        shop.root,
        auth: staffAuthenticator(),
        observability: const Observability(logs: LogPolicy.json(write: printOnFailure)),
      ).valueOrNull!;
    });

    Future<MkResponse> send(MkRequest request) async {
      final handled = await app.handle(request.toRaw(codecs: app.codecs).valueOrNull!);
      await handled.afterResponse?.call();
      return MkResponse.read(handled, codecs: app.codecs);
    }

    test('the seed gives the products of localRoot, and a second run changes nothing', () async {
      await shop.root.sqlite!.writer.script(File(SqliteTest.seed).readAsStringSync());
      final products = await ShopDeps.unbound(shop.root).products.all();
      final expected = [...seedProducts]..sort((a, b) => a.id.value.compareTo(b.id.value));
      expect(
        [for (final p in products.valueOrNull ?? const <Product>[]) p.id.value],
        [
          for (final p in expected) p.id.value,
        ],
      );
      expect(await shop.rows('SELECT count(*) AS n FROM orders'), [
        {'n': 3},
      ]);
    });

    test('GetProduct reads the seed: 200, 404 for a draft and 410 for a discontinued product', () async {
      expect(await send(MkRequest.get('/products/prd_1')), allOf(hasStatus(200), hasHeader('etag', ['"prd_1.1"'])));
      expect(await send(MkRequest.get('/products/prd_draft')), hasStatus(404));
      expect(await send(MkRequest.get('/products/prd_old')), hasStatus(410));
    });

    test('ExportProducts and ListProducts read with no write connection', () async {
      final export = await send(MkRequest.get('/exports/products'));
      expect((export.data! as Map<String, Object?>)['items'], hasLength(4));
      final list = await send(MkRequest.get('/catalog').query('sort', '-updatedAt'));
      expect(list, hasStatus(200));
      expect((list.data! as Map<String, Object?>)['items'], hasLength(2));
    });

    test('the health check runs SELECT 1 on the database', () async {
      final results = [for (final check in shopHealthChecks(shop.root)) await check.run()];
      expect([for (final result in results) (result.name, result.health)], [('database', const Health.healthy())]);
    });
  });

  runCreateProductSuite('SQLite', () async => SqliteShopUnderTest(await newRoot()));
  runCreateRefundSuite('SQLite', () async => SqliteRefundShopUnderTest(await newRoot(), MkClock(start)));
}
