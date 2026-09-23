/// The root of the shop service.
library;

import 'products/product_store.dart';

/// The things that live for the whole process: the stores, and later the pools and the clients.
///
/// `localRoot` makes a root in memory. A runtime with a database makes its own root.
final class ShopRoot {
  /// Makes the root.
  const ShopRoot({required this.products});

  /// The products.
  final ProductStore products;
}
