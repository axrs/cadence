/// The event `ProductCreated`.
///
/// `CreateProductHandler` records the event. The engine keeps it in the outbox until the commit, and then the shop
/// publishes it on its event bus. Other services can read the event with [ProductCreated.contract].
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../rules/product_rules.dart';

part 'product_created.g.dart';

/// The state of a new product in a `ProductCreated` event.
enum EventProductStatus {
  /// The product is not public.
  draft,

  /// The product is public.
  published,
}

/// The event that the shop publishes when it makes a product.
///
/// The event goes through the outbox. The shop publishes it on the topic `product.created`, with the effect id as
/// the id of the event. A consumer can get the same event two times. Use the id to find a repeated event.
@OutgoingContract(name: 'ProductCreated')
final class ProductCreated {
  /// Makes the event.
  const ProductCreated({required this.productId, required this.sku, required this.name, required this.status});

  /// The public id of the product, for example `prd_3`.
  @Rule(ProductRules.id)
  final String productId;

  /// The stock keeping unit.
  @Rule(ProductRules.sku)
  final String sku;

  /// The name.
  @Rule(ProductRules.name)
  final String name;

  /// The state of the product when the shop made it.
  final EventProductStatus status;

  /// The contract of the event. Each key is always there.
  static const contract = _$ProductCreatedContract;

  @override
  bool operator ==(Object other) =>
      other is ProductCreated &&
      other.productId == productId &&
      other.sku == sku &&
      other.name == name &&
      other.status == status;

  @override
  int get hashCode => Object.hash(productId, sku, name, status);

  @override
  String toString() => 'ProductCreated($productId, $sku, ${status.name})';
}
