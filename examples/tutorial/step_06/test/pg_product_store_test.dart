import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sql/cadence_sql.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:postgres/postgres.dart' show Pool;
import 'package:test/test.dart';
import 'package:tutorial_step_06/service/app.dart';
import 'package:tutorial_step_06/service/pg_product_store.dart';
import 'package:tutorial_step_06/service/product_store.dart';
import 'package:tutorial_step_06/service/staff.dart';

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
    app = MkApp(
      routes: serviceRoutes,
      authenticator: const StaffAuthenticator(),
      dependencies: ShopDeps.postgres(pool),
      work: const ShopUnitOfWork(),
    );
  });
  tearDown(() => pool.close());

  test(
    'on Postgres, CreateProduct keeps the product, and a second product with the name gives 409',
    () async {
      final name = 'Lamp ${DateTime.now().microsecondsSinceEpoch}';
      final created = await app.send(
        MkRequest.post('/products', data: {'name': name, 'priceCents': 100}).bearer('local-editor'),
      );
      expect(created, hasStatus(201));
      final id = (created.data! as Map<String, Object?>)['id'];
      expect(await app.send(MkRequest.get('/products/$id')), hasData({'id': id, 'name': name, 'priceCents': 100}));
      final again = await app.send(
        MkRequest.post('/products', data: {'name': name.toUpperCase(), 'priceCents': 1}).bearer('local-editor'),
      );
      expect(again, hasIssue(code: 'shop.product_name_taken', pointer: '/body/name'));
    },
    skip: _url.isEmpty ? 'Set DATABASE_URL to run the test on Postgres.' : false,
  );

  test(
    'on Postgres, UpdateProduct needs the current ETag, and DeleteProduct removes the product',
    () async {
      final name = 'Chair ${DateTime.now().microsecondsSinceEpoch}';
      final created = await app.send(
        MkRequest.post('/products', data: {'name': name, 'priceCents': 100}).bearer('local-editor'),
      );
      final id = (created.data! as Map<String, Object?>)['id'];
      final put = MkRequest(
        HttpMethod.put,
        '/products/$id',
        data: {'name': name, 'priceCents': 200},
      ).bearer('local-editor');
      expect(await app.send(put.header('if-match', '"$id.1"')), hasHeader('etag', ['"$id.2"']));
      expect(await app.send(put.header('if-match', '"$id.1"')), hasProblem(status: 412));
      final delete = MkRequest(HttpMethod.delete, '/products/$id').bearer('local-admin').header('if-match', '"$id.2"');
      expect(await app.send(delete), hasStatus(204));
      expect(await app.send(MkRequest.get('/products/$id')), hasProblem(status: 404));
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
