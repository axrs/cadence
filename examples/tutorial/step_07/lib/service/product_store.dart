/// The products and their store.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../contracts/products.dart';

// #docregion product
/// A product, as the service keeps it.
final class Product {
  /// Makes the product.
  const Product({required this.id, required this.name, required this.priceCents, this.version = 1});

  /// The public id, for example `prd_1`.
  final String id;

  /// The name.
  final String name;

  /// The price in cents.
  final int priceCents;

  /// The version. Each change adds one. The `ETag` of the product comes from it.
  final int version;
}
// #enddocregion product

// #docregion store
/// Keeps the products.
abstract interface class ProductStore {
  /// Gives the product with the [id], or `null` if there is no product with the id.
  ///
  /// If the store fails, the result is a `Fail`. This method does not throw.
  Future<Checked<Product?>> findById(String id);

  /// Gives the products that agree with the [search], by name.
  ///
  /// If the store fails, the result is a `Fail`. This method does not throw.
  Future<Checked<List<Product>>> search(ProductSearch search);

  /// Creates a product with a new id, and gives it.
  ///
  /// If an other product has the [name], the result is a `Fail` with [ProductNameTaken]. Upper and lower case are
  /// the same. This method does not throw.
  Future<Checked<Product>> create({required String name, required int priceCents});

  /// Writes the [changed] product. The version of [changed] must be one more than the version in the store.
  ///
  /// If an other product has the name, the result is a `Fail` with [ProductNameTaken]. If the product changed after
  /// the request read it, the result is a `Fail` with `PreconditionFailed`. This method does not throw.
  Future<Checked<Product>> update(Product changed);

  /// Deletes the [product], if its version is the version in the store.
  ///
  /// If the product changed after the request read it, the result is a `Fail` with `PreconditionFailed`. This
  /// method does not throw.
  Future<Checked<void>> delete(Product product);
}

/// A search of the store. Each field that is `null` does not filter.
typedef ProductSearch = ({String? text, int? minPriceCents, int? maxPriceCents, int limit});

/// A [ProductStore] in memory.
final class InMemoryProductStore implements ProductStore {
  /// Makes the store with the [products].
  InMemoryProductStore([Iterable<Product> products = const []])
    : _products = {for (final product in products) product.id: product};

  final Map<String, Product> _products;

  /// The number of the next id: one more than the largest number in an id of the products. Thus a new product
  /// does not replace a product of the seed, for example a seed with only `prd_2`.
  late int _next =
      _products.keys.map((id) => int.tryParse(id.replaceFirst('prd_', '')) ?? 0).fold(0, (a, b) => a > b ? a : b) + 1;

  @override
  Future<Checked<Product?>> findById(String id) async => Pass(_products[id]);

  @override
  Future<Checked<List<Product>>> search(ProductSearch search) async {
    final text = search.text?.toLowerCase();
    final found = [
      for (final product in _products.values)
        if ((text == null || product.name.toLowerCase().contains(text)) &&
            product.priceCents >= (search.minPriceCents ?? 0) &&
            product.priceCents <= (search.maxPriceCents ?? product.priceCents))
          product,
    ]..sort((a, b) => a.name.compareTo(b.name));
    return Pass(found.take(search.limit).toList());
  }

  // #docregion create
  @override
  Future<Checked<Product>> create({required String name, required int priceCents}) async {
    if (_products.values.any((product) => product.name.toLowerCase() == name.toLowerCase())) {
      return Fail(Issues.single(ProductNameTaken(name), at: IssuePath.body / 'name'));
    }
    final product = Product(id: 'prd_${_next++}', name: name, priceCents: priceCents);
    _products[product.id] = product;
    return Pass(product);
  }
  // #enddocregion create

  @override
  Future<Checked<Product>> update(Product changed) async {
    if (_products.values.any((p) => p.id != changed.id && p.name.toLowerCase() == changed.name.toLowerCase())) {
      return Fail(Issues.single(ProductNameTaken(changed.name), at: IssuePath.body / 'name'));
    }
    if (_products[changed.id]?.version != changed.version - 1) {
      return Fail(Issues.single(const PreconditionFailed('If-Match')));
    }
    _products[changed.id] = changed;
    return Pass(changed);
  }

  @override
  Future<Checked<void>> delete(Product product) async {
    if (_products[product.id]?.version != product.version) {
      return Fail(Issues.single(const PreconditionFailed('If-Match')));
    }
    _products.remove(product.id);
    return Checked.ok;
  }
}
// #enddocregion store
