/// The store of the products.
///
/// The handlers see only the interface `ProductStore`. `InMemoryProductStore` keeps the rows in memory, and
/// `PgProductStore` in `pg_product_store.dart` keeps them in Postgres.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/shop_contracts.dart';

import '../memory_guard.dart';
import 'product.dart';
import 'product_list.dart';

/// The fields of a product that a client gives. The store adds the id, the version and the times.
final class NewProduct {
  /// Makes the fields.
  const NewProduct({
    required this.sku,
    required this.name,
    required this.description,
    required this.price,
    required this.supplierId,
    required this.status,
    this.images = const [],
  });

  /// The stock keeping unit.
  final Sku sku;

  /// The name.
  final String name;

  /// The description, or `null`.
  final String? description;

  /// The price for a customer.
  final Money price;

  /// The supplier.
  final SupplierId supplierId;

  /// The state in the catalog.
  final ProductStatus status;

  /// The images, in their order.
  final List<ProductImage> images;
}

/// A search for published products. See `IncomingSearchProducts` for the meaning of each field.
final class ProductSearch {
  /// Makes the search.
  const ProductSearch({
    this.text,
    this.minPrice,
    this.maxPrice,
    this.currency,
    this.sort = ProductSort.name,
    this.limit = 20,
  });

  /// A text that the SKU, the name or the description contains, or `null`.
  final String? text;

  /// The lowest price, or `null`. It has the same currency as [currency].
  final Money? minPrice;

  /// The highest price, or `null`. It has the same currency as [currency].
  final Money? maxPrice;

  /// The currency of the price, or `null` for all currencies.
  final String? currency;

  /// The sequence of the result.
  final ProductSort sort;

  /// The maximum number of products.
  final int limit;
}

/// Reads and writes the products.
abstract interface class ProductStore {
  /// Gives the product [id], or `null` if there is no product with this id.
  ///
  /// If a row does not agree with the row contract, gives a `Fail` with one `ContractViolation`.
  Future<Checked<Product?>> findById(ProductId id);

  /// Gives the id of the product with the [sku], or `null` if the SKU is free.
  Future<Checked<ProductId?>> findIdBySku(Sku sku);

  /// Keeps [product] as a new product, and gives it with its id, its version `1` and its times.
  ///
  /// If an other product has the same SKU, gives a `Fail` with `SkuTaken`.
  Future<Checked<Product>> create(NewProduct product);

  /// Keeps [product] in place of the product with the same id, if that product still has the version of [product].
  /// Gives the product with the next version and the new time of the last change.
  ///
  /// If an other request changed the product first, gives a `Fail` with `PreconditionFailed('If-Match')`. If there
  /// is no product with the id, gives a `Fail` with `NotFound`.
  Future<Checked<Product>> update(Product product);

  /// Deletes [product], if the product with the same id still has the version of [product].
  ///
  /// If an other request changed the product first, gives a `Fail` with `PreconditionFailed('If-Match')`. If there
  /// is no product with the id, gives a `Fail` with `NotFound`.
  Future<Checked<void>> delete(Product product);

  /// Gives the published products that agree with [search], in the sequence of `search.sort`.
  ///
  /// If a row does not agree with the row contract, gives a `Fail` with one `ContractViolation`.
  Future<Checked<List<Product>>> search(ProductSearch search);

  /// Gives the page of the published products that [request] asks for, with the [filter].
  ///
  /// If a row does not agree with the row contract, gives a `Fail` with one `ContractViolation`.
  Future<Checked<Page<Product>>> list(PageRequest<ListSort> request, ProductFilter filter);

  /// Gives each product, also the drafts and the discontinued products, in the sequence of the ids.
  ///
  /// If a row does not agree with the row contract, gives a `Fail` with one `ContractViolation`.
  Future<Checked<List<Product>>> all();
}

/// The last number of the ids of new rows, as a sequence of a database. A rollback does not change it.
final class MemoryIdSequence {
  /// The last number that a new row got. It is 0 before the first row.
  int last = 0;
}

/// A [ProductStore] in memory. It keeps each product as a row, the same as a table of a database.
///
/// Each read parses the row with [row], so a bad row gives a `ContractViolation`, the same as a database row.
final class InMemoryProductStore implements ProductStore {
  /// Makes the store with the products [seed].
  ///
  /// The store uses [now] for the times of a new product. The default is the clock of the machine.
  InMemoryProductStore([Iterable<Product> seed = const [], DateTime Function()? now])
    : _rows = {},
      _now = now ?? DateTime.now,
      _work = null,
      _guard = null,
      _ids = MemoryIdSequence() {
    seed.forEach(put);
  }

  /// Makes the store on the [rows] of a `MemoryTransaction`. The store writes to [rows].
  ///
  /// If you give [work], the store calls `work.check()` before each read and each write. A closed work refuses them.
  /// If you give [guard], the store also calls it before each read and each write. Give the [ids] of the database,
  /// so that each store of the database uses the same sequence.
  InMemoryProductStore.on(
    Map<String, Map<String, Object?>> rows, {
    DateTime Function()? now,
    Work<Object?>? work,
    MemoryGuard? guard,
    MemoryIdSequence? ids,
  }) : _rows = rows,
       _now = now ?? DateTime.now,
       _work = work,
       _guard = guard,
       _ids = ids ?? MemoryIdSequence();

  /// The last id that a new product got.
  final MemoryIdSequence _ids;

  /// The rows of the table, by id. They are the rows of a transaction, or the committed rows.
  final Map<String, Map<String, Object?>> _rows;

  /// The clock of the times of a change.
  final DateTime Function() _now;

  /// The work of the request. If it is not `null`, the store calls `work.check()` before each call.
  final Work<Object?>? _work;

  /// The guard of the transaction: the time limit, the read-only state and the isolation.
  final MemoryGuard? _guard;

  /// Gives the `Fail` of the checks of the work and the guard, or `null` if the store can continue.
  ///
  /// Give [write] `true` for a call that changes a row. Give [row] if the call reads only that row.
  Fail<Never>? _refused({bool write = false, String? row}) {
    for (final check in [_work?.check(), _guard?.call(write: write, row: row)]) {
      if (check case Fail(:final issues)) return Fail(issues);
    }
    return null;
  }

  /// The rule of a row of the table `products`. A row can have more columns, so the rule is not strict.
  static const row = ObjectRule<Product>(_read, strict: false);

  /// Reads a product from a row. A bad row gives a `ContractViolation`.
  static Checked<Product> _read(ObjectReader f) {
    final id = f.required('product_id', const Mapped(ProductRules.id, ProductId.new));
    final sku = f.required('sku', const Mapped(ProductRules.sku, Sku.new));
    final name = f.required('name', ProductRules.name);
    final description = f.nullable('description', ProductRules.description);
    final price = f.required('price_minor', const Integer(min: 0));
    final cost = f.required('cost_minor', const Integer(min: 0));
    final currency = f.required('currency', MoneyRules.currency);
    final supplierId = f.required('supplier_id', const Mapped(Uuid(), SupplierId.new));
    final status = f.required('status', const Choice(ProductStatus.values));
    final version = f.required('version', const Integer(min: 1));
    final createdAt = f.required('created_at', const Timestamp());
    final updatedAt = f.required('updated_at', const Timestamp());
    final images = f.withDefault('images', const Many(_image), const <ProductImage>[]);
    return f.build(
      () => Product(
        id: id.value,
        sku: sku.value,
        name: name.value,
        description: description.value,
        price: Money.minor(price.value, currency.value),
        costPrice: Money.minor(cost.value, currency.value),
        supplierId: supplierId.value,
        status: status.value,
        images: images.value,
        version: version.value,
        createdAt: createdAt.value,
        updatedAt: updatedAt.value,
      ),
    );
  }

  /// The rule of an image in a row.
  static const _image = ObjectRule<ProductImage>(_readImage);

  /// Reads an image from a row.
  static Checked<ProductImage> _readImage(ObjectReader f) {
    final url = f.required('url', const TextRule.uri(schemes: {'https'}));
    final alt = f.nullable('alt', const TextRule());
    return f.build(() => ProductImage(url: url.value, alt: alt.value));
  }

  /// The row of [product]. The images are in the row, in the column `images`. A database keeps them in an other
  /// table.
  static Map<String, Object?> toRow(Product product) => {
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
    'created_at': DataTimestamp(product.createdAt),
    'updated_at': DataTimestamp(product.updatedAt),
    'images': [
      for (final image in product.images) {'url': image.url, 'alt': image.alt},
    ],
  };

  /// Keeps [product]. It replaces a product with the same id.
  void put(Product product) => _rows[product.id.value] = toRow(product);

  /// Keeps each of the [products].
  void putAll(Iterable<Product> products) => products.forEach(put);

  /// Keeps [data] as the row of [id], with no check. Use it to test a bad row.
  void putRow(ProductId id, Map<String, Object?> data) => _rows[id.value] = data;

  @override
  Future<Checked<Product?>> findById(ProductId id) async =>
      _refused(row: id.value) ??
      switch (_rows[id.value]) {
        null => const Pass(null),
        final data => row.parse(data, context: const ParseContext.row('products')),
      };

  @override
  Future<Checked<ProductId?>> findIdBySku(Sku sku) async {
    if (_refused() case final refused?) return refused;
    for (final MapEntry(:key, :value) in _rows.entries) {
      if (value['sku'] == sku.value) return Pass(ProductId(key));
    }
    return const Pass(null);
  }

  /// Gives the next id of the sequence that is free: `prd_1`, `prd_2` and so on. The cost price of a new product is
  /// `0`.
  ///
  /// The sequence only increases, as a sequence of a database. Thus a new product never gets the id of a deleted
  /// product, and an old `ETag` does not agree with it.
  @override
  Future<Checked<Product>> create(NewProduct product) async {
    if (_refused(write: true) case final refused?) return refused;
    if (_rows.values.any((data) => data['sku'] == product.sku.value)) {
      return Fail(Issues.single(SkuTaken(product.sku.value)));
    }
    var next = _ids.last + 1;
    while (_rows.containsKey('prd_$next')) {
      next++;
    }
    _ids.last = next;
    final now = _now().toUtc();
    final created = Product(
      id: ProductId('prd_$next'),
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
    put(created);
    return Pass(created);
  }

  /// Compares the versions, and then writes the row. The memory store has no other writers between the two steps.
  @override
  Future<Checked<Product>> update(Product product) async {
    if (_refused(write: true, row: product.id.value) case final refused?) return refused;
    final current = _rows[product.id.value];
    if (current == null) return Fail(Issues.single(NotFound('product', product.id.value)));
    if (current['version'] != product.version) return Fail(Issues.single(const PreconditionFailed('If-Match')));
    final updated = Product(
      id: product.id,
      sku: product.sku,
      name: product.name,
      description: product.description,
      price: product.price,
      costPrice: product.costPrice,
      supplierId: product.supplierId,
      status: product.status,
      images: product.images,
      version: product.version + 1,
      createdAt: product.createdAt,
      updatedAt: _now().toUtc(),
    );
    put(updated);
    return Pass(updated);
  }

  /// Reads each row, so a bad row gives a `ContractViolation`, the same as a scan of a table. Products with the same
  /// name or price are in the sequence of their ids.
  @override
  Future<Checked<List<Product>>> search(ProductSearch search) async {
    if (_refused() case final refused?) return refused;
    final found = <Product>[];
    for (final data in _rows.values) {
      switch (row.parse(data, context: const ParseContext.row('products'))) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(value: final product) when _matches(product, search):
          found.add(product);
        case Pass():
      }
    }
    found.sort((a, b) {
      final order = switch (search.sort) {
        .name => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        .priceUp => a.price.minor.compareTo(b.price.minor),
        .priceDown => b.price.minor.compareTo(a.price.minor),
      };
      return order != 0 ? order : a.id.value.compareTo(b.id.value);
    });
    return Pass(found.take(search.limit).toList());
  }

  /// Reads each row, the same as a scan of a table, and pages the products with `listInMemory`.
  @override
  Future<Checked<Page<Product>>> list(PageRequest<ListSort> request, ProductFilter filter) async =>
      (await all()).andThen((products) => listInMemory(products, request, filter));

  /// Reads each row, the same as a scan of a table.
  @override
  Future<Checked<List<Product>>> all() async {
    if (_refused() case final refused?) return refused;
    final found = <Product>[];
    for (final data in _rows.values) {
      switch (row.parse(data, context: const ParseContext.row('products'))) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(value: final product):
          found.add(product);
      }
    }
    return Pass(found..sort((a, b) => a.id.value.compareTo(b.id.value)));
  }

  /// Whether the [product] is published and agrees with each field of the [search].
  static bool _matches(Product product, ProductSearch search) {
    if (product.status != .published) return false;
    if (search.currency case final currency? when product.price.currency != currency) return false;
    if (search.minPrice case final min? when product.price.minor < min.minor) return false;
    if (search.maxPrice case final max? when product.price.minor > max.minor) return false;
    if (search.text?.toLowerCase() case final text?) {
      final fields = [product.sku.value, product.name, product.description ?? ''];
      if (!fields.any((field) => field.toLowerCase().contains(text))) return false;
    }
    return true;
  }

  /// Compares the versions, and then removes the row. The memory store has no other writers between the two steps.
  @override
  Future<Checked<void>> delete(Product product) async {
    if (_refused(write: true, row: product.id.value) case final refused?) return refused;
    final current = _rows[product.id.value];
    if (current == null) return Fail(Issues.single(NotFound('product', product.id.value)));
    if (current['version'] != product.version) return Fail(Issues.single(const PreconditionFailed('If-Match')));
    _rows.remove(product.id.value);
    return Checked.ok;
  }
}
