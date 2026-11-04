# Step 4: Postgres and one transaction

Keep the products in Postgres, with one transaction for each request. The handlers do not change. This page
describes cadence 0.1, a pre-release.

At the start you have [step 3](step-03.md): products in memory. At the end the service uses Postgres when it has a
database, and memory in the tests.

## The files

<!-- files: step_04 -->
| File | Change | What it has |
|---|---|---|
| `pubspec.yaml` | Changed | `cadence_sql` and `postgres` |
| `bin/server.dart` | Changed | The dev root is now asynchronous |
| `migrations/V1__products.sql` | New | The table of the products, for Flyway |
| `dev_data/R__products.sql` | New | The three products of the dev database |
| `lib/service/pg_product_store.dart` | New | `PgProductStore` |
| `lib/service/app.dart` | Changed | The pool in `ShopDeps`, the unit of work `ShopUnitOfWork`, and a dev root with Postgres |
| `test/pg_product_store_test.dart` | New | The tests on Postgres |

No contract changed, so the snapshot is the same.

## A store on Postgres

`ProductStore` was an interface from step 1, so Postgres is one more implementation. cadence does not change the
schema of a database: a migration tool does that. The table is in a migration file for
[Flyway](https://flywaydb.org). It has a unique index on the lower-case name, so the database refuses a second
product with the name, also when two requests come at the same time:

<!-- sample: ../../examples/tutorial/step_04/migrations/V1__products.sql#table -->
```sql
-- The table of the products, and the sequence of their ids.
-- The unique index on the lower-case name makes the name unique. Two requests at the same time cannot both get the
-- name.
CREATE SEQUENCE product_ids;

CREATE TABLE products (
  product_id text PRIMARY KEY,
  name text NOT NULL,
  price_cents integer NOT NULL
);

CREATE UNIQUE INDEX products_name ON products (lower(name));
```

Flyway applies each file of `migrations` once, in the sequence of its version (`V1`, `V2`, …). Do not change a file
after a database got it: the next steps add files.

The store runs each statement in the transaction of the request. A statement gives a `Checked` value and does not
throw, so `create` turns the row that the index refused into `ProductNameTaken`:

<!-- sample: ../../examples/tutorial/step_04/lib/service/pg_product_store.dart#store -->
```dart
/// A [ProductStore] in the table `products` of a Postgres database.
///
/// The files of `migrations` make the table. Apply them with Flyway before the first request.
final class PgProductStore implements ProductStore {
  /// Makes a store in the transaction [tx] of a request.
  ///
  /// The store calls `work.check()` before each statement. If the work of the request is closed, or is the work of
  /// a different request, the store gives a `Fail` and does not use the transaction.
  PgProductStore(PgTx this.tx, {Work<Object?>? work}) : _pool = null, _work = work;

  /// Makes a store with no transaction. Each call runs in a short transaction of its own, from the [pool].
  PgProductStore.unbound(PgPool pool) : tx = null, _pool = pool, _work = null;

  /// The transaction of the request, or `null` for a store with no transaction.
  final PgTx? tx;

  final PgPool? _pool;
  final Work<Object?>? _work;

  static final _findById = Sql.named('SELECT product_id, name, price_cents FROM products WHERE product_id = @id');

  static final _search = Sql.named(
    'SELECT product_id, name, price_cents FROM products '
    "WHERE (@text::text IS NULL OR lower(name) LIKE '%' || lower(@text::text) || '%') "
    'AND price_cents >= coalesce(@min::integer, 0) '
    'AND (@max::integer IS NULL OR price_cents <= @max::integer) '
    'ORDER BY name LIMIT @limit',
  );

  static final _insert = Sql.named(
    "INSERT INTO products (product_id, name, price_cents) VALUES ('prd_' || nextval('product_ids'), @name, @price) "
    'ON CONFLICT DO NOTHING RETURNING product_id, name, price_cents',
  );

  @override
  Future<Checked<Product?>> findById(String id) => _run(
    (tx) async => (await tx.execute(_findById, parameters: {'id': id})).map(
      (rows) => rows.isEmpty ? null : _read(rows.single),
    ),
  );

  @override
  Future<Checked<List<Product>>> search(ProductSearch search) => _run(
    (tx) async => (await tx.execute(
      _search,
      parameters: {
        'text': search.text,
        'min': search.minPriceCents,
        'max': search.maxPriceCents,
        'limit': search.limit,
      },
    )).map((rows) => [for (final row in rows) _read(row)]),
  );

  @override
  Future<Checked<Product>> create({required String name, required int priceCents}) => _run(
    (tx) async => (await tx.execute(_insert, parameters: {'name': name, 'price': priceCents})).andThen(
      (rows) => rows.isEmpty
          // The unique index refused the row: an other product has the name.
          ? Fail(Issues.single(ProductNameTaken(name), at: IssuePath.body / 'name'))
          : Pass(_read(rows.single)),
    ),
  );

  // The query selects these columns, so the row has each index.
  // ignore: avoid-unsafe-collection-methods
  Product _read(ResultRow row) => Product(id: row[0]! as String, name: row[1]! as String, priceCents: row[2]! as int);

  /// Runs [body] in the transaction of the request. A store with no transaction begins a short one.
  Future<Checked<T>> _run<T>(Future<Checked<T>> Function(PgTx tx) body) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    if (tx case final tx?) return body(tx);
    switch (await _pool!.begin(const WorkOptions())) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: final own):
        final result = await body(own);
        await (result.isPass ? own.commit() : own.rollback());
        return result;
    }
  }
}
```

## One transaction for each request

A **unit of work** begins a transaction before the handler runs, and ends it after the handler replies. The default
commits a reply with a status below 400, and rolls back each other reply. A handler never commits or rolls back.

An app has two types of dependencies. The **root** (`R`) is made one time for each process, for example the pool. The
**dependencies of one request** (`D`) are bound to the transaction of that request. Here both are `ShopDeps`: the
unit of work makes a new `ShopDeps` with a store in the transaction. Thus the app is still a `SimpleApp<ShopDeps>`.
An app whose root has a different type, for example a pool and settings, uses `App<R, D>`, and its unit of work
turns an `R` into a `D`. [Units of work](../concepts/units-of-work.md) explains this.

`ShopDeps` gets the pool, and `ShopDeps.bound` makes the dependencies of one request: a store in the transaction of
that request. The root has no pool in the tests, so `ShopUnitOfWork` uses the root as it is:

<!-- sample: ../../examples/tutorial/step_04/lib/service/app.dart#work -->
```dart
/// The unit of work of the service: one Postgres transaction for each request.
///
/// If the root has no pool, the stores are in memory, and each request uses the root.
final class ShopUnitOfWork implements UnitOfWork<ShopDeps, ShopDeps> {
  /// Makes the unit of work.
  const ShopUnitOfWork();

  static final _postgres = SqlUnitOfWork<ShopDeps, ShopDeps, PgTx>(
    begin: (root, options) => root.pool!.begin(options),
    bind: ShopDeps.bound,
    commit: (tx) => tx.commit(),
    rollback: (tx) => tx.rollback(),
    unbound: (root) => root,
  );

  static final _memory = TransactionUnitOfWork<ShopDeps, ShopDeps, ShopDeps>(
    begin: (root, options) async => Pass(root),
    bind: (root, transaction, work) => root,
    commit: (transaction) async => const Pass(null),
    rollback: (transaction) async => const Pass(null),
    unbound: (root) => root,
  );

  @override
  Future<Checked<Work<ShopDeps>>> begin(
    ShopDeps root, {
    required String requestId,
    WorkOptions options = const WorkOptions(),
  }) => (root.pool == null ? _memory : _postgres).begin(root, requestId: requestId, options: options);

  @override
  RetryPolicy get retry => const RetryPolicy();

  @override
  ShopDeps Function(ShopDeps root) get unbound =>
      (root) => root;
}
```

`buildShopApp` changes in one line: `work: const ShopUnitOfWork()`. The route factories still take
`deps.products`, so `GetProductHandler`, `SearchProductsHandler` and `CreateProductHandler` do not change.
[Units of work, transactions and effects](../concepts/units-of-work.md) explains the options, the retries and the
read-only transactions.

## The dev root

`devRoot` reads `DATABASE_URL`. With no value, the store is in memory, and you need no database. With a value, the
root uses that database and does not change it. Before the start, apply `migrations`, and on a dev database also
`dev_data`, which adds the three products.

If you have Docker or Podman, `examples/tutorial/compose.yaml` starts Postgres and applies the files of a step:

```sh
cd examples/tutorial
STEP=step_04 docker compose up -d
cd step_04
DATABASE_URL='postgresql://postgres:dev@127.0.0.1:5432/postgres?sslmode=disable' cadence dev
```

With no container runtime, use any Postgres and the Flyway command line:
`flyway migrate -locations=filesystem:migrations,filesystem:dev_data` in `step_04`, with the URL, the user and the
password of the database.

## Check it

The tests of steps 1 to 3 still run in memory. The new tests run the same app on Postgres, with the unit of work:

<!-- sample: ../../examples/tutorial/step_04/test/pg_product_store_test.dart#test -->
```dart
void main() {
  late PgPool pool;
  late MkApp<ShopDeps> app;

  setUp(() async {
    pool = PgPool(Pool<Object?>.withUrl(_url));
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
```

They need a database with the files of `migrations` and `dev_data`, for example the one of `compose.yaml`. Without
`DATABASE_URL` they are skipped:

```sh
cadence check
dart test
DATABASE_URL='postgresql://postgres:dev@127.0.0.1:5432/postgres?sslmode=disable' dart test
```

Next: [Step 5: Update and delete with ETags](step-05.md).
