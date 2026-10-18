/// The store of the products in Postgres.
///
/// `ShopDeps.boundPostgres` makes this store on the transaction of each request. It has the same behavior as
/// `MemoryProductStore` in `product_store.dart`, so the handlers and their tests do not change.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:cadence_sql/cadence_sql.dart';
import 'package:postgres/postgres.dart';
import 'package:shop_contracts/shop_contracts.dart';

import 'product.dart';
import 'product_list.dart';
import 'product_store.dart';

/// A [ProductStore] on the table `products` of a Postgres database.
///
/// The store reads each row with the row contract of [MemoryProductStore.row]. Thus a bad row gives a
/// `ContractViolation`, the same as in memory.
final class PgProductStore implements ProductStore {
  /// Makes the store on the transaction [tx] of a work.
  ///
  /// If you give [work], the store calls `work.check()` before each call. The store uses [now] for the times of a
  /// change. The default is the clock of the machine.
  PgProductStore(PgTx this.tx, {Work<Object?>? work, DateTime Function()? now})
    : _pool = null,
      _work = work,
      _now = now ?? DateTime.now;

  /// Makes a store with no work. Each call runs in a short transaction of its own, from the [pool].
  ///
  /// A route with `WorkScope.none` uses this store, for example a long export.
  PgProductStore.unbound(PgPool pool, {DateTime Function()? now})
    : tx = null,
      _pool = pool,
      _work = null,
      _now = now ?? DateTime.now;

  /// The transaction of the work, or `null` for a store with no work.
  final PgTx? tx;

  /// The pool of a store with no transaction, or `null`.
  final PgPool? _pool;

  /// The work of the request. If it is not `null`, the store calls `work.check()` before each call.
  final Work<Object?>? _work;

  /// The clock of the times of a change.
  final DateTime Function() _now;

  /// The statements that make the sequence of the ids and the table `products`, if they are not there.
  static const schema = [
    'CREATE SEQUENCE IF NOT EXISTS product_ids',
    '''
CREATE TABLE IF NOT EXISTS products (
  product_id text PRIMARY KEY,
  sku text NOT NULL UNIQUE,
  name text NOT NULL,
  description text,
  price_minor bigint NOT NULL,
  cost_minor bigint NOT NULL,
  currency text NOT NULL,
  supplier_id text NOT NULL,
  status text NOT NULL,
  version integer NOT NULL,
  created_at timestamptz NOT NULL,
  updated_at timestamptz NOT NULL,
  images jsonb NOT NULL DEFAULT '[]'
)''',
  ];

  /// The statement that keeps a product with its id. It does nothing if the id or the SKU is taken.
  static final insert = Sql.named('''
INSERT INTO products (product_id, sku, name, description, price_minor, cost_minor, currency, supplier_id, status,
  version, created_at, updated_at, images)
VALUES (@product_id, @sku, @name, @description, @price_minor, @cost_minor, @currency, @supplier_id, @status,
  @version, @created_at, @updated_at, @images:jsonb)
ON CONFLICT DO NOTHING
RETURNING product_id''');

  /// The statement that moves the sequence of the ids after the largest id `prd_<n>` of the table.
  static const syncIds = '''
SELECT setval('product_ids', coalesce(max(substring(product_id FROM '^prd_([0-9]+)\$')::bigint), 0) + 1, false)
FROM products''';

  /// The columns of a product that each read gives. The rule `MemoryProductStore.row` reads them by name.
  static const _columns =
      'product_id, sku, name, description, price_minor, cost_minor, currency, supplier_id, status, version, '
      'created_at, updated_at, images';

  /// Gives the product with the id `@id`.
  static final _findById = Sql.named('SELECT $_columns FROM products WHERE product_id = @id');

  /// Gives the id of the product with the SKU `@sku`.
  static final _findIdBySku = Sql.named('SELECT product_id FROM products WHERE sku = @sku');

  /// Gives one row if the product `@id` exists.
  static final _exists = Sql.named('SELECT 1 FROM products WHERE product_id = @id');

  /// Gives the next id of a product, for example `prd_5`.
  static final _nextId = Sql.named("SELECT 'prd_' || nextval('product_ids')");

  /// Replaces the fields of a product, only if its version is still `@version`.
  static final _update = Sql.named('''
UPDATE products SET sku = @sku, name = @name, description = @description, price_minor = @price_minor,
  cost_minor = @cost_minor, currency = @currency, supplier_id = @supplier_id, status = @status,
  version = version + 1, updated_at = @updated_at, images = @images:jsonb
WHERE product_id = @product_id AND version = @version
RETURNING $_columns''');

  /// Deletes a product, only if its version is still `@version`.
  static final _delete = Sql.named('DELETE FROM products WHERE product_id = @product_id AND version = @version');

  /// Gives each product, in the sequence of the ids.
  static final _all = Sql.named('SELECT $_columns FROM products ORDER BY product_id');

  /// The parameters of the [product], in the names of the columns.
  static Map<String, Object?> parametersOf(Product product) => {
    'product_id': product.id.value,
    'sku': product.sku.value,
    'name': product.name,
    'description': product.description,
    'price_minor': product.price.minor,
    'cost_minor': product.costPrice.minor,
    'currency': product.price.currency,
    'supplier_id': product.supplierId.value,
    'status': product.status.name,
    'version': product.version,
    'created_at': product.createdAt.toUtc(),
    'updated_at': product.updatedAt.toUtc(),
    'images': [
      for (final image in product.images) {'url': image.url, 'alt': image.alt},
    ],
  };

  @override
  Future<Checked<Product?>> findById(ProductId id) => _run(
    (tx) async => (await tx.execute(_findById, parameters: {'id': id.value})).andThen(
      (rows) => rows.isEmpty ? const Pass(null) : _read(rows.single),
    ),
  );

  @override
  Future<Checked<ProductId?>> findIdBySku(Sku sku) => _run(
    (tx) async => (await tx.execute(_findIdBySku, parameters: {'sku': sku.value})).map(
      (rows) => rows.isEmpty ? null : ProductId(rows.single.single! as String),
    ),
  );

  /// Gives the next id of the sequence `product_ids`: `prd_3`, `prd_4` and so on. The cost price of a new product is
  /// `0`.
  @override
  Future<Checked<Product>> create(NewProduct product) => _run((tx) async {
    final String id;
    switch (await tx.execute(_nextId)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: final rows):
        id = rows.single.single! as String;
    }
    final now = _now().toUtc();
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
    return (await tx.execute(insert, parameters: parametersOf(created))).andThen(
      (rows) => rows.isEmpty ? Fail(Issues.single(SkuTaken(product.sku.value))) : Pass(created),
    );
  });

  /// Writes the row if its version is still the version of [product], in one statement.
  ///
  /// If an other product has the new SKU, gives a `Fail` with `SkuTaken`.
  @override
  Future<Checked<Product>> update(Product product) => _run((tx) async {
    final parameters = {...parametersOf(product), 'updated_at': _now().toUtc()}..remove('created_at');
    switch (await tx.execute(_update, parameters: parameters)) {
      case Fail(:final issues):
        return _skuTaken(issues, product.sku) ?? Fail(issues);
      case Pass(value: final rows) when rows.isNotEmpty:
        return _read(rows.single).andThen((read) => read == null ? _missing(product.id) : Pass(read));
      case Pass():
        return _changedOrMissing(tx, product.id);
    }
  });

  /// Deletes the row if its version is still the version of [product], in one statement.
  @override
  Future<Checked<void>> delete(Product product) => _run((tx) async {
    final deleted = await tx.execute(
      _delete,
      parameters: {'product_id': product.id.value, 'version': product.version},
    );
    return switch (deleted) {
      Fail(:final issues) => Fail(issues),
      Pass(value: final rows) when rows.affectedRows > 0 => Checked.ok,
      Pass() => await _changedOrMissing(tx, product.id),
    };
  });

  /// Gives the published products that agree with [search]. A text search compares with no case, and has no
  /// special characters.
  @override
  Future<Checked<List<Product>>> search(ProductSearch search) => _run((tx) async {
    final order = switch (search.sort) {
      ProductSort.name => 'lower(name), product_id',
      ProductSort.priceUp => 'price_minor, product_id',
      ProductSort.priceDown => 'price_minor DESC, product_id',
    };
    final query = Sql.named('''
SELECT $_columns FROM products
WHERE status = 'published'
  AND (@currency::text IS NULL OR currency = @currency::text)
  AND (@min::bigint IS NULL OR price_minor >= @min::bigint)
  AND (@max::bigint IS NULL OR price_minor <= @max::bigint)
  AND (@text::text IS NULL OR strpos(lower(sku), lower(@text::text)) > 0 OR strpos(lower(name), lower(@text::text)) > 0
    OR strpos(lower(coalesce(description, '')), lower(@text::text)) > 0)
ORDER BY $order
LIMIT @limit''');
    final found = await tx.execute(
      query,
      parameters: {
        'currency': search.currency,
        'min': search.minPrice?.minor,
        'max': search.maxPrice?.minor,
        'text': search.text,
        'limit': search.limit,
      },
    );
    return found.andThen(_readAll);
  });

  /// Gives a page of the published products, with `Keyset` and `SqlFilter`. The query reads one more row than the
  /// limit, to know if there is a next page.
  @override
  Future<Checked<Page<Product>>> list(PageRequest<ListSort> request, ProductFilter filter) => _run((tx) async {
    final parts = Keyset.of(request, columns: listColumns, tieBreaker: listTieBreaker).andThen(
      (keyset) => SqlFilter.of(listFilters(filter), columns: listFilterColumns).map((where) => (keyset, where)),
    );
    return parts.flatMap((parts) async {
      final (keyset, where) = parts;
      final query = Sql.indexed(
        "SELECT $_columns FROM products WHERE status = 'published' AND ${where.sql} AND ${keyset.boundary} "
        'ORDER BY ${keyset.orderBy} LIMIT ${keyset.fetch}',
        substitution: '?',
      );
      final found = await tx.execute(query, parameters: [...where.params, ...keyset.params]);
      return found.andThen(_readAll).map(keyset.page);
    });
  });

  @override
  Future<Checked<List<Product>>> all() => _run((tx) async => (await tx.execute(_all)).andThen(_readAll));

  /// Runs [body] in the transaction of the work. A store with no work runs it in a new transaction, and commits it.
  Future<Checked<T>> _run<T>(Future<Checked<T>> Function(PgTx tx) body) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    if (tx case final tx?) return body(tx);
    final Checked<PgTx> begun = await _pool!.begin(const WorkOptions());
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
  Future<Checked<Never>> _changedOrMissing(PgTx tx, ProductId id) async =>
      switch (await tx.execute(_exists, parameters: {'id': id.value})) {
        Fail(:final issues) => Fail(issues),
        Pass(value: final rows) when rows.isEmpty => _missing(id),
        Pass() => Fail(Issues.single(const PreconditionFailed('If-Match'))),
      };

  /// Gives `NotFound` for the product [id].
  static Checked<Never> _missing(ProductId id) => Fail(Issues.single(NotFound('product', id.value)));

  /// Gives `SkuTaken` if the [issues] are a violation of the unique SKU, else `null`.
  static Fail<Never>? _skuTaken(Issues issues, Sku sku) => switch (issues.single.kind) {
    Unexpected(error: ServerException(code: '23505', constraintName: 'products_sku_key')) => Fail(
      Issues.single(SkuTaken(sku.value)),
    ),
    _ => null,
  };

  static Checked<List<Product>> _readAll(Result rows) {
    final products = <Product>[];
    for (final row in rows) {
      switch (_read(row)) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(:final value):
          products.add(value!);
      }
    }
    return Pass(products);
  }

  /// Reads a row with the row contract. The times become `DataTimestamp`, the same as in the memory store.
  static Checked<Product?> _read(ResultRow row) {
    final data = <String, Object?>{
      ...row.toColumnMap(),
      for (final column in ['created_at', 'updated_at'])
        if (row.toColumnMap()[column] case final DateTime time) column: DataTimestamp(time.toUtc()),
    };
    return MemoryProductStore.row.parse(data, context: const ParseContext.row('products'));
  }
}
