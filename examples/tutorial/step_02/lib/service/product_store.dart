/// The products and their store.
library;

import 'package:cadence_contract/cadence_contract.dart';

// #docregion product
/// A product, as the service keeps it.
final class Product {
  /// Makes the product.
  const Product({required this.id, required this.name, required this.priceCents});

  /// The public id, for example `prd_1`.
  final String id;

  /// The name.
  final String name;

  /// The price in cents.
  final int priceCents;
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
}

/// A search of the store. Each field that is `null` does not filter.
typedef ProductSearch = ({String? text, int? minPriceCents, int? maxPriceCents, int limit});

/// A [ProductStore] in memory.
final class InMemoryProductStore implements ProductStore {
  /// Makes the store with the [products].
  InMemoryProductStore([Iterable<Product> products = const []])
    : _products = {for (final product in products) product.id: product};

  final Map<String, Product> _products;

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
}
// #enddocregion store
