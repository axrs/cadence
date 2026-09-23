/// The internal models, stores and handlers of the shop service. Only the server uses this library.
library;

export 'products/product.dart';
export 'products/product_responses.dart';
export 'products/product_store.dart';

/// The dependencies that the routes of the shop service get for each request.
///
/// It has no stores yet.
final class ShopDeps {
  /// Makes the dependencies.
  const ShopDeps();
}
