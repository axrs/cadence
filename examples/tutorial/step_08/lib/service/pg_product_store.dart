/// The store of the products on Postgres.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sql/cadence_sql.dart';
import 'package:postgres/postgres.dart' show ResultRow, Sql;

import '../contracts/products.dart';
import 'product_store.dart';

// #docregion schema
/// The statements that make the table `products`, if it is not there.
///
/// The unique index on the lower-case name makes the name unique. Two requests at the same time cannot both get
/// the name.
const productSchema = [
  'CREATE SEQUENCE IF NOT EXISTS product_ids',
  'CREATE TABLE IF NOT EXISTS products (product_id text PRIMARY KEY, name text NOT NULL, price_cents integer NOT NULL)',
  'CREATE UNIQUE INDEX IF NOT EXISTS products_name ON products (lower(name))',
  'ALTER TABLE products ADD COLUMN IF NOT EXISTS version integer NOT NULL DEFAULT 1',
];
// #enddocregion schema

// #docregion store
/// A [ProductStore] in the table `products` of a Postgres database.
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

  static final _findById = Sql.named(
    'SELECT product_id, name, price_cents, version FROM products WHERE product_id = @id',
  );

  static final _search = Sql.named(
    'SELECT product_id, name, price_cents, version FROM products '
    "WHERE (@text::text IS NULL OR lower(name) LIKE '%' || lower(@text::text) || '%') "
    'AND price_cents >= coalesce(@min::integer, 0) '
    'AND (@max::integer IS NULL OR price_cents <= @max::integer) '
    'ORDER BY name LIMIT @limit',
  );

  static final _insert = Sql.named(
    "INSERT INTO products (product_id, name, price_cents) VALUES ('prd_' || nextval('product_ids'), @name, @price) "
    'ON CONFLICT DO NOTHING RETURNING product_id, name, price_cents, version',
  );

  static final _nameTaken = Sql.named(
    'SELECT 1 FROM products WHERE lower(name) = lower(@name) AND product_id <> @id',
  );

  static final _update = Sql.named(
    'UPDATE products SET name = @name, price_cents = @price, version = @version '
    'WHERE product_id = @id AND version = @version - 1',
  );

  static final _delete = Sql.named('DELETE FROM products WHERE product_id = @id AND version = @version');

  // #docregion list
  @override
  Future<Checked<Page<Product>>> list(PageRequest<ListSort> request) => _run(
    (tx) async => switch (Keyset.of(request, columns: listColumns, tieBreaker: listTieBreaker)) {
      Fail(:final issues) => Fail(issues),
      Pass(value: final keyset) => (await tx.execute(
        Sql.indexed(
          'SELECT product_id, name, price_cents, version FROM products '
          'WHERE ${keyset.boundary} ORDER BY ${keyset.orderBy} LIMIT ${keyset.fetch}',
          substitution: '?',
        ),
        parameters: keyset.params,
      )).map((rows) => keyset.page([for (final row in rows) _read(row)])),
    },
  );
  // #enddocregion list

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

  // #docregion update
  @override
  Future<Checked<Product>> update(Product changed) => _run((tx) async {
    switch (await tx.execute(_nameTaken, parameters: {'name': changed.name, 'id': changed.id})) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: final rows) when rows.isNotEmpty:
        return Fail(Issues.single(ProductNameTaken(changed.name), at: IssuePath.body / 'name'));
      case Pass():
        break;
    }
    final parameters = {
      'id': changed.id,
      'name': changed.name,
      'price': changed.priceCents,
      'version': changed.version,
    };
    // No row changed: an other request changed the product after this request read it.
    return (await tx.execute(_update, parameters: parameters)).andThen(
      (rows) => rows.affectedRows == 0 ? Fail(Issues.single(const PreconditionFailed('If-Match'))) : Pass(changed),
    );
  });
  // #enddocregion update

  @override
  Future<Checked<void>> delete(Product product) => _run(
    (tx) async => (await tx.execute(_delete, parameters: {'id': product.id, 'version': product.version})).andThen(
      (rows) => rows.affectedRows == 0 ? Fail(Issues.single(const PreconditionFailed('If-Match'))) : Checked.ok,
    ),
  );

  Product _read(ResultRow row) => Product(
    id: row[0]! as String,
    name: row[1]! as String,
    priceCents: row[2]! as int,
    version: row[3]! as int,
  );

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
// #enddocregion store

/// Makes the table of the products in one transaction, and adds each product of [seed] that is not there.
///
/// Each statement does nothing if its table or its product is there. Thus the function can run at each start. If
/// the database is not available, the result is a `Fail`. This function does not throw.
Future<Checked<void>> migrateShop(PgPool pool, {Iterable<Product> seed = const []}) async {
  switch (await pool.begin(const WorkOptions(), lazy: false)) {
    case Fail(:final issues):
      return Fail(issues);
    case Pass(value: final tx):
      final statements = <(Object, Map<String, Object?>?)>[
        for (final statement in [...productSchema, ...PgIdempotencyStore.schema]) (statement, null),
        for (final product in seed)
          (
            Sql.named(
              'INSERT INTO products (product_id, name, price_cents) VALUES (@id, @name, @price) ON CONFLICT DO NOTHING',
            ),
            {'id': product.id, 'name': product.name, 'price': product.priceCents},
          ),
        // The sequence must not give an id of the seed again.
        ("SELECT setval('product_ids', greatest((SELECT count(*) FROM products), 1))", null),
      ];
      for (final (statement, parameters) in statements) {
        if (await tx.execute(statement, parameters: parameters) case Fail(:final issues)) {
          await tx.rollback();
          return Fail(issues);
        }
      }
      return tx.commit();
  }
}
