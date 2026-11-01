/// The samples of the guide to SQLite.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sqlite/cadence_sqlite.dart';

// #docregion deps
/// The dependencies of a request: the transaction of its work, and the work.
final class ShopDeps {
  /// Makes the dependencies of the root, with no transaction.
  const ShopDeps(this.database) : tx = null, work = null;

  /// Makes the dependencies of a request in the transaction [tx].
  ShopDeps.bound(ShopDeps root, SqliteTx this.tx, Work<ShopDeps> this.work) : database = root.database;

  /// The SQLite database of the service.
  final SqliteDatabase database;

  /// The transaction of the request, or `null` for the root.
  final SqliteTx? tx;

  /// The work of the request, or `null` for the root.
  final Work<ShopDeps>? work;
}
// #enddocregion deps

// #docregion app
/// Builds the app on the SQLite [database]. Each request runs in one transaction.
///
/// The stores of the idempotency keys, the outbox and the jobs use the transaction of the request.
Checked<App<ShopDeps, ShopDeps>> buildShopApp(SqliteDatabase database, List<Route<Object?, ShopDeps>> routes) =>
    App.build<ShopDeps, ShopDeps>(
      routes: routes,
      root: ShopDeps(database),
      work: SqliteUnitOfWork<ShopDeps, ShopDeps>(database: (root) => root.database, bind: ShopDeps.bound),
      idempotency: (deps) => SqliteIdempotencyStore(deps.tx!, work: deps.work),
      outbox: (deps) => SqliteOutboxStore(deps.tx!, work: deps.work),
      jobStore: (deps) => SqliteJobStore(deps.tx!, work: deps.work),
      outboxRelay: null,
    );
// #enddocregion app

// #docregion open
/// Opens the database file of the service at [path], and makes its app.
///
/// Apply the files of `lib/sql/sqlite` of `cadence_sqlite`, and the migrations of the service, before the start.
Future<Checked<App<ShopDeps, ShopDeps>>> openShop(String path, List<Route<Object?, ShopDeps>> routes) async =>
    switch (await SqliteDatabase.open(path)) {
      Fail(:final issues) => Fail(issues),
      Pass(value: final database) => buildShopApp(database, routes),
    };
// #enddocregion open

/// The sorts of a list of products.
enum ProductSort {
  /// By the time that the product was made.
  createdAt,

  /// By the name of the product.
  name,
}

/// A product in a list.
typedef Product = ({String id, String name, DateTime createdAt});

// #docregion list
/// Reads one page of the products in the transaction [tx], with the [filters] and the paging of [request].
Future<Checked<Page<Product>>> listProducts(
  SqliteTx tx,
  PageRequest<ProductSort> request,
  Map<String, Filter<Object?>?> filters,
) async {
  final Checked<SqliteKeyset<Product, ProductSort>> keyset = SqliteKeyset.of(
    request,
    columns: {
      ProductSort.createdAt: SqliteSortColumn(
        'created_at',
        (product) => product.createdAt,
        // The column keeps a time as microseconds. The cursor keeps it as an ISO 8601 text.
        param: (key) => DateTime.parse(key?.toString() ?? '').microsecondsSinceEpoch,
      ),
      ProductSort.name: SqliteSortColumn('name', (product) => product.name),
    },
    tieBreaker: SqliteSortColumn('product_id', (product) => product.id),
  );
  final where = SqliteFilter.of(filters, columns: const {'name': SqliteFilterColumn('name')});
  switch ((keyset, where)) {
    case (Pass(value: final page), Pass(value: final filter)):
      final rows = await tx.execute(
        'SELECT product_id, name, created_at FROM products WHERE ${filter.sql} AND ${page.boundary} '
        'ORDER BY ${page.orderBy} LIMIT ${page.fetch}',
        [...filter.params, ...page.params],
      );
      return rows.map((result) => page.page([for (final row in result.rows) _productOf(row)]));
    case (Fail(:final issues), _) || (_, Fail(:final issues)):
      return Fail(issues);
  }
}
// #enddocregion list

Product _productOf(Map<String, Object?> row) => (
  id: row['product_id'] as String? ?? '',
  name: row['name'] as String? ?? '',
  createdAt: DateTime.fromMicrosecondsSinceEpoch(row['created_at'] as int? ?? 0, isUtc: true),
);
