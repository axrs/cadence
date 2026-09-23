/// The dependencies of the shop service.
library;

import 'products/product_store.dart';

/// The dependencies that the routes of the shop service get for each request.
final class ShopDeps {
  /// Makes the dependencies.
  const ShopDeps({required this.products});

  /// Makes the dependencies for a test. Each store that you do not give is an empty store in memory.
  ///
  /// Give only the stores that the test checks, for example a recording mock of a store.
  factory ShopDeps.fake({ProductStore? products}) => ShopDeps(products: products ?? MemoryProductStore());

  /// The products.
  final ProductStore products;
}
