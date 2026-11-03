/// The store of the products on Postgres.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sql/cadence_sql.dart';
import 'package:postgres/postgres.dart' show ResultRow, Sql;

import '../contracts/products.dart';
import 'product_store.dart';

// #docregion store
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
// #enddocregion store
