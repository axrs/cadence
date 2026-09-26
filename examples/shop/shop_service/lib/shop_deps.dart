/// The dependencies of the shop service.
library;

import 'package:cadence/cadence.dart';

import 'memory_database.dart';
import 'memory_idempotency_store.dart';
import 'products/product_store.dart';
import 'shop_root.dart';

/// The dependencies that the routes of the shop service get for each request.
final class ShopDeps {
  /// Makes the dependencies.
  const ShopDeps({required this.products, required this.idempotency});

  /// Makes the dependencies for a test. Each store that you do not give is an empty store in memory.
  ///
  /// Give only the stores that the test checks, for example a recording mock of a store.
  factory ShopDeps.fake({ProductStore? products, IdempotencyStore? idempotency}) => ShopDeps(
    products: products ?? MemoryProductStore(),
    idempotency: idempotency ?? MemoryIdempotencyStore.on({}),
  );

  /// Makes the dependencies of a request in the [transaction]. Each store calls `work.check()` before each call.
  factory ShopDeps.bound(ShopRoot root, MemoryTransaction transaction, Work<ShopDeps> work) =>
      ShopDeps(products: transaction.products(work), idempotency: transaction.idempotency(work));

  /// Makes the dependencies of a request with no transaction, from the committed rows of the [root].
  factory ShopDeps.unbound(ShopRoot root) =>
      ShopDeps(products: root.database.products, idempotency: root.database.idempotency);

  /// The products.
  final ProductStore products;

  /// The idempotency keys. The engine claims, completes and releases them. The handlers do not use this store.
  final IdempotencyStore idempotency;
}
