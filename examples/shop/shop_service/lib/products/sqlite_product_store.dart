/// The store of the products in SQLite.
///
/// `ShopDeps.boundSqlite` makes this store on the transaction of each request. It has the same behavior as
/// `InMemoryProductStore` in `product_store.dart`, so the handlers and their tests do not change.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:cadence_sqlite/cadence_sqlite.dart';
import 'package:shop_contracts/shop_contracts.dart';

import 'product.dart';
import 'product_store.dart';

/// A [ProductStore] on the table `products` of a SQLite database.
///
/// The file `sqlite/migrations/V1__products.sql` makes the table. Apply it with Flyway before the first request.
///
/// The store reads each row with the row contract of [InMemoryProductStore.row]. Thus a bad row gives a
/// `ContractViolation`, the same as in memory.
final class SqliteProductStore implements ProductStore {
  /// Makes the store on the transaction [tx] of a work.
  ///
  /// If you give [work], the store calls `work.check()` before each call. The store uses [now] for the times of a
  /// change. The default is the clock of the machine.
  SqliteProductStore(SqliteTx this.tx, {Work<Object?>? work, DateTime Function()? now})
    : _database = null,
      _work = work,
      _nowBuilder = now ?? DateTime.now;

  /// Makes a store with no work. Each call runs in a short transaction of its own, on the [database].
  ///
  /// A route with `WorkScope.none` uses this store, for example a long export. A read does not wait for the writes.
  SqliteProductStore.unbound(SqliteDatabase database, {DateTime Function()? now})
    : tx = null,
      _database = database,
      _work = null,
      _nowBuilder = now ?? DateTime.now;

  /// The transaction of the work, or `null` for a store with no work.
  final SqliteTx? tx;

  /// The database of a store with no transaction, or `null`.
  final SqliteDatabase? _database;

  /// The work of the request. If it is not `null`, the store calls `work.check()` before each call.
  final Work<Object?>? _work;

  /// The clock of the times of a change.
  final DateTime Function() _nowBuilder;

  /// The columns of a product, in the sequence of [valuesOf].
  static const _columns =
      'product_id, sku, name, description, price_minor, cost_minor, currency, supplier_id, status, version, '
      'created_at, updated_at, images';

  /// The statement that keeps a product with its id. It does nothing if the id or the SKU is taken.
  static const insert =
      'INSERT INTO products ($_columns) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT DO NOTHING RETURNING product_id';

  static const _findById = 'SELECT $_columns FROM products WHERE product_id = ?';

  static const _findIdBySku = 'SELECT product_id FROM products WHERE sku = ?';

  static const _exists = 'SELECT 1 AS found FROM products WHERE product_id = ?';

  /// Adds a row to the counter of the ids, and gives its number.
  static const _nextId = 'INSERT INTO product_ids DEFAULT VALUES RETURNING n';

  /// Replaces the fields of a product, only if its version is still the version of the product.
  static const _update = '''
UPDATE products SET sku = ?2, name = ?3, description = ?4, price_minor = ?5, cost_minor = ?6, currency = ?7,
  supplier_id = ?8, status = ?9, version = version + 1, updated_at = ?12, images = ?13
WHERE product_id = ?1 AND version = ?10
RETURNING $_columns''';

  static const _delete = 'DELETE FROM products WHERE product_id = ? AND version = ?';

  static const _all = 'SELECT $_columns FROM products ORDER BY product_id';

  /// The extended result code of SQLite for a violation of a `UNIQUE` key.
  static const _uniqueViolation = 2067;

  /// The values of the [product], in the sequence of the columns of `products`.
  static List<Object?> valuesOf(Product product) => [
    product.id.value,
    product.sku.value,
    product.name,
    product.description,
    product.price.minor,
    product.costPrice.minor,
    product.price.currency,
    product.supplierId.value,
    product.status.name,
    product.version,
    product.createdAt.toUtc().microsecondsSinceEpoch,
    product.updatedAt.toUtc().microsecondsSinceEpoch,
    jsonEncode([
      for (final image in product.images) {'url': image.url, 'alt': image.alt},
    ]),
  ];

  @override
  Future<Checked<Product?>> findById(ProductId id) => _run(
    (open) async => (await open.execute(_findById, parameters: [id.value])).andThen(
      (result) => switch (result.rows.firstOrNull) {
        final row? => _read(row),
        null => const Pass(null),
      },
    ),
  );

  @override
  Future<Checked<ProductId?>> findIdBySku(Sku sku) => _run(
    (open) async => (await open.execute(_findIdBySku, parameters: [sku.value])).map(
      (result) => switch (result.rows.firstOrNull?['product_id']) {
        final String id => ProductId(id),
        _ => null,
      },
    ),
  );

  /// Gives the next id of the counter `product_ids`: `prd_3`, `prd_4` and so on. The cost price of a new product is
  /// `0`.
  @override
  Future<Checked<Product>> create(NewProduct product) => _run(write: true, (open) async {
    final String id;
    switch (await open.execute(_nextId)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        id = 'prd_${value.rows.firstOrNull?['n'] ?? 0}';
    }
    final now = _nowBuilder().toUtc();
    final created = Product(
      id: ProductId(id),
      sku: product.sku,
      name: product.name,
      description: product.description,
      price: product.price,
      costPrice: Money.minor(0, product.price.currency),
      supplierId: product.supplierId,
      status: product.status,
      images: product.images,
      version: 1,
      createdAt: now,
      updatedAt: now,
    );
    return (await open.execute(insert, parameters: valuesOf(created))).andThen(
      (result) => result.rows.isEmpty ? Fail(Issues.single(SkuTaken(product.sku.value))) : Pass(created),
    );
  });

  /// Writes the row if its version is still the version of [product], in one statement.
  ///
  /// If an other product has the new SKU, gives a `Fail` with `SkuTaken`.
  @override
  Future<Checked<Product>> update(Product product) => _run(write: true, (open) async {
    final values = valuesOf(product);
    // The parameter ?12 is the time of the change.
    values[11] = _nowBuilder().toUtc().microsecondsSinceEpoch;
    switch (await open.execute(_update, parameters: values)) {
      case Fail(:final issues):
        return _skuTaken(issues, product.sku) ?? Fail(issues);
      case Pass(:final value):
        if (value.rows.firstOrNull case final row?) {
          return _read(row).andThen((read) => read == null ? _missing(product.id) : Pass(read));
        }
        return _changedOrMissing(open, product.id);
    }
  });

  /// Deletes the row if its version is still the version of [product], in one statement.
  @override
  Future<Checked<void>> delete(Product product) => _run(write: true, (open) async {
    final deleted = await open.execute(_delete, parameters: [product.id.value, product.version]);
    return switch (deleted) {
      Fail(:final issues) => Fail(issues),
      Pass(:final value) when value.updatedRows > 0 => Checked.ok,
      Pass() => await _changedOrMissing(open, product.id),
    };
  });

  /// Gives the published products that agree with [search]. A text search compares with no case, and has no
  /// special characters. SQLite changes the case of ASCII letters only.
  @override
  Future<Checked<List<Product>>> search(ProductSearch search) => _run((open) async {
    final order = switch (search.sort) {
      .name => 'lower(name), product_id',
      .priceUp => 'price_minor, product_id',
      .priceDown => 'price_minor DESC, product_id',
    };
    final query =
        '''
SELECT $_columns FROM products
WHERE status = 'published'
  AND (?1 IS NULL OR currency = ?1)
  AND (?2 IS NULL OR price_minor >= ?2)
  AND (?3 IS NULL OR price_minor <= ?3)
  AND (?4 IS NULL OR instr(lower(sku), lower(?4)) > 0 OR instr(lower(name), lower(?4)) > 0
    OR instr(lower(coalesce(description, '')), lower(?4)) > 0)
ORDER BY $order
LIMIT ?5''';
    final found = await open.execute(
      query,
      parameters: [
        search.currency,
        search.minPrice?.minor,
        search.maxPrice?.minor,
        search.text,
        search.limit,
      ],
    );
    return found.andThen(_readAll);
  });

  /// Gives a page of the published products, with `SqliteKeyset` and `SqliteFilter`. The query reads one more row
  /// than the limit, to know if there is a next page.
  @override
  Future<Checked<Page<Product>>> list(PageRequest<ListSort> request, ProductFilter filter) => _run((open) async {
    final parts = SqliteKeyset.of(request, columns: sqliteListColumns, tieBreaker: sqliteListTieBreaker).andThen(
      (keyset) => SqliteFilter.of(
        {'currency': filter.currency, 'name': filter.name},
        columns: sqliteListFilterColumns,
      ).map((where) => (keyset, where)),
    );
    return parts.flatMap((both) async {
      final (keyset, where) = both;
      final found = await open.execute(
        "SELECT $_columns FROM products WHERE status = 'published' AND ${where.sql} AND ${keyset.boundary} "
        'ORDER BY ${keyset.orderBy} LIMIT ${keyset.fetch}',
        parameters: [...where.params, ...keyset.params],
      );
      return found.andThen(_readAll).map(keyset.page);
    });
  });

  @override
  Future<Checked<List<Product>>> all() => _run((open) async => (await open.execute(_all)).andThen(_readAll));

  /// Runs [body] in the transaction of the work.
  ///
  /// A store with no work runs it in a new transaction, and commits it. The transaction of a read does not wait for
  /// the writes. The transaction of a [write] waits for the write connection.
  Future<Checked<T>> _run<T>(Future<Checked<T>> Function(SqliteTx tx) body, {bool write = false}) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    if (tx case final bound?) return body(bound);
    final database = _database;
    if (database == null) return Fail(Issues.single(Unexpected(StateError('The store has no database.'))));
    final begun = await SqliteTx.begin(
      database,
      WorkOptions(readOnly: !write),
      queueTimeout: const Duration(seconds: 5),
    );
    switch (begun) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: final own):
        final result = await body(own);
        if (result is Fail) {
          await own.rollback();
          return result;
        }
        return switch (await own.commit()) {
          Fail(:final issues) => Fail(issues),
          Pass() => result,
        };
    }
  }

  /// After an update or a delete that changed no row: the version changed, or the product is not there.
  Future<Checked<Never>> _changedOrMissing(SqliteTx open, ProductId id) async =>
      switch (await open.execute(_exists, parameters: [id.value])) {
        Fail(:final issues) => Fail(issues),
        Pass(:final value) when value.rows.isEmpty => _missing(id),
        Pass() => Fail(Issues.single(const PreconditionFailed('If-Match'))),
      };

  /// Gives `NotFound` for the product [id].
  static Checked<Never> _missing(ProductId id) => Fail(Issues.single(NotFound('product', id: id.value)));

  /// Gives `SkuTaken` if the [issues] are a violation of the unique SKU, else `null`.
  static Fail<Never>? _skuTaken(Issues issues, Sku sku) {
    if (issues.firstOrNull?.kind case Unexpected(
      error: SqliteError(extendedCode: _uniqueViolation, :final message),
    ) when message.contains('products.sku')) {
      return .new(Issues.single(SkuTaken(sku.value)));
    }
    return null;
  }

  static Checked<List<Product>> _readAll(SqliteResult result) {
    final products = <Product>[];
    for (final row in result.rows) {
      switch (_read(row)) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(value: final product?):
          products.add(product);
        case Pass():
      }
    }
    return Pass(products);
  }

  /// Reads a row with the row contract. The times become `DataTimestamp`, and the images become a list, the same as
  /// in the memory store.
  static Checked<Product?> _read(Map<String, Object?> row) {
    final data = <String, Object?>{
      ...row,
      for (final column in ['created_at', 'updated_at'])
        if (row[column] case final int us) column: DataTimestamp(DateTime.fromMicrosecondsSinceEpoch(us, isUtc: true)),
      if (row['images'] case final String images) 'images': jsonDecode(images),
    };
    return InMemoryProductStore.row.parse(data, context: const ParseContext.row('products'));
  }
}

/// The column of each sort of the list on SQLite. The cursor keeps a time as an ISO 8601 text, and the column keeps
/// it as microseconds.
final Map<ListSort, SqliteSortColumn<Product>> sqliteListColumns = {
  ListSort.name: SqliteSortColumn('name', (p) => p.name),
  ListSort.updatedAt: SqliteSortColumn(
    'updated_at',
    (p) => p.updatedAt,
    param: (key) => DateTime.parse(key?.toString() ?? '').microsecondsSinceEpoch,
  ),
};

/// The tie-breaker of the list on SQLite: the id of the product.
final sqliteListTieBreaker = SqliteSortColumn<Product>('product_id', (p) => p.id.value);

/// The column of each filter of the list on SQLite.
const sqliteListFilterColumns = {'currency': SqliteFilterColumn('currency'), 'name': SqliteFilterColumn('name')};
