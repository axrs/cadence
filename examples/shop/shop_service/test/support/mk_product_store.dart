/// A recording mock of the product store, in the hand-written fake pattern.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_service/shop_service.dart';

/// A call to a [ProductStore].
sealed class ProductStoreCall {}

/// A call of `findById`.
final class FindProduct extends ProductStoreCall {
  /// Makes the call for the product [id].
  FindProduct(this.id);

  /// The id of the product.
  final ProductId id;

  @override
  String toString() => 'FindProduct(${id.value})';
}

/// A [ProductStore] that gives the answers of its queue [mk], and records each call.
final class MkProductStore implements ProductStore {
  /// The answers and the calls.
  final mk = MkQueue<ProductStoreCall, Checked<Product?>>(name: 'products');

  @override
  Future<Checked<Product?>> findById(ProductId id) => mk.reply(FindProduct(id));
}
