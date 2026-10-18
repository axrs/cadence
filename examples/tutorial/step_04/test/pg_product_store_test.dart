import 'dart:io';

import 'package:cadence_sql/cadence_sql.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:postgres/postgres.dart' show Pool;
import 'package:test/test.dart';
import 'package:tutorial_step_04/service/app.dart';
import 'package:tutorial_step_04/service/pg_product_store.dart';
import 'package:tutorial_step_04/service/product_store.dart';

/// The URL of the database of the test. Run `cadence dev --with postgres` for a database, and give its URL.
final _url = Platform.environment['DATABASE_URL'] ?? '';

// #docregion test
void main() {
  late PgPool pool;
  late MkApp<ShopDeps> app;

  setUp(() async {
    pool = PgPool(Pool<Object?>.withUrl(_url));
    await migrateShop(
      pool,
      seed: const [Product(id: 'prd_1', name: 'Desk lamp', priceCents: 4500)],
    );
    app = MkApp(routes: serviceRoutes, dependencies: ShopDeps.postgres(pool), work: const ShopUnitOfWork());
  });
  tearDown(() => pool.close());

  test(
    'on Postgres, CreateProduct keeps the product, and a second product with the name gives 409',
    () async {
      final name = 'Lamp ${DateTime.now().microsecondsSinceEpoch}';
      final created = await app.send(MkRequest.post('/products', data: {'name': name, 'priceCents': 100}));
      expect(created, hasStatus(201));
      final id = (created.data! as Map<String, Object?>)['id'];
      expect(await app.send(MkRequest.get('/products/$id')), hasData({'id': id, 'name': name, 'priceCents': 100}));
      final again = await app.send(MkRequest.post('/products', data: {'name': name.toUpperCase(), 'priceCents': 1}));
      expect(again, hasIssue(code: 'shop.product_name_taken', pointer: '/body/name'));
    },
    skip: _url.isEmpty ? 'Set DATABASE_URL to run the test on Postgres.' : false,
  );

  test(
    'on Postgres, SearchProducts finds the products of the seed',
    () async {
      final res = await app.send(MkRequest.get('/products').query('q', 'desk lamp'));
      expect(res.data, {
        'items': [
          {'id': 'prd_1', 'name': 'Desk lamp', 'priceCents': 4500},
        ],
      });
    },
    skip: _url.isEmpty ? 'Set DATABASE_URL to run the test on Postgres.' : false,
  );
}
// #enddocregion test
