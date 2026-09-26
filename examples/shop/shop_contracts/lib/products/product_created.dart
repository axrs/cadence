/// The event `ProductCreated`.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../rules/product_rules.dart';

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
final class ProductCreated {
  /// Makes the event.
  const ProductCreated({required this.productId, required this.sku, required this.name, required this.status});

  /// The public id of the product, for example `prd_3`.
  final String productId;

  /// The stock keeping unit.
  final String sku;

  /// The name.
  final String name;

  /// The state of the product when the shop made it.
  final EventProductStatus status;

  /// The contract of the event. Each key is always there.
  static const contract = Contract<ProductCreated>(name: 'ProductCreated', schema: ObjectRule(_read), toData: _toData);

  static Checked<ProductCreated> _read(ObjectReader f) {
    final productId = f.required('productId', ProductRules.id);
    final sku = f.required('sku', ProductRules.sku);
    final name = f.required('name', ProductRules.name);
    final status = f.required('status', const Choice(EventProductStatus.values));
    return f.build(() => ProductCreated(productId: productId(), sku: sku(), name: name(), status: status()));
  }

  static Object? _toData(ProductCreated e) => {
    'productId': e.productId,
    'sku': e.sku,
    'name': e.name,
    'status': e.status.name,
  };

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
