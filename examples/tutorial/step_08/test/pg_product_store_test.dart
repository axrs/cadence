import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_sql/cadence_sql.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:postgres/postgres.dart' show Pool;
import 'package:test/test.dart';
import 'package:tutorial_step_08/service/app.dart';
import 'package:tutorial_step_08/service/effects.dart';
import 'package:tutorial_step_08/service/pg_product_store.dart';
import 'package:tutorial_step_08/service/product_feed.dart';
import 'package:tutorial_step_08/service/product_store.dart';
import 'package:tutorial_step_08/service/staff.dart';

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
      effects: shopEffects,
      dependencies: ShopDeps.postgres(pool, feed: MemoryProductFeed()),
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
    'on Postgres, the app keeps the key in the transaction of the request, and replays the response',
    () async {
      final feed = MemoryProductFeed();
      final real = buildShopApp(
        ShopDeps.postgres(pool, feed: feed, cursorKeys: const ['tutorial-test-key-for-cursors-only-0000']),
        auth: const StaffAuthenticator(),
      ).valueOrNull!;
      final name = 'Shelf ${DateTime.now().microsecondsSinceEpoch}';
      RawRequest post(String requestId) => RawRequest(
        method: HttpMethod.post,
        uri: Uri.parse('/products'),
        headers: Headers.of({
          'content-type': 'application/json',
          'authorization': 'Bearer local-editor',
          'idempotency-key': 'key-of-${name.replaceAll(' ', '-')}',
        }),
        body: RequestBody.bytes(utf8.encode(jsonEncode({'name': name, 'priceCents': 100}))),
        meta: RequestMeta(requestId: requestId, source: 'test'),
      );
      // A runtime sends the response, and then runs the work after the response, such as the effects.
      Future<RawResponse> send(RawRequest request) async {
        final handled = await real.handle(request);
        await handled.afterResponse?.call();
        return handled.response;
      }

      final first = await send(post('req_first'));
      final again = await send(post('req_again'));
      expect((first.status, again.status), (201, 201));
      expect(utf8.decode(again.body.bytes!), utf8.decode(first.body.bytes!));
      expect(feed.messages, hasLength(1));
    },
    skip: _url.isEmpty ? 'Set DATABASE_URL to run the test on Postgres.' : false,
  );

  test(
    'on Postgres, ListProducts gives each product one time, page after page, by name',
    () async {
      final names = <String>[];
      String? cursor;
      do {
        var request = MkRequest.get('/catalog').query('limit', '2');
        if (cursor != null) request = request.query('cursor', cursor);
        final res = await app.send(request);
        expect(res, hasStatus(200));
        final body = res.data! as Map<String, Object?>;
        names.addAll([for (final item in body['items']! as List) (item as Map)['name'] as String]);
        cursor = (body['page']! as Map)['next'] as String?;
      } while (cursor != null);
      expect(names, contains('Desk lamp'));
      expect(names.toSet(), hasLength(names.length));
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
