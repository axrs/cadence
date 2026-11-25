/// The public contracts of the products.
///
/// This file imports only `cadence_contract`. Thus a client can use it.
library;

import 'package:cadence_contract/cadence_contract.dart';

// #docregion rules
/// The rules of the fields of a product.
abstract final class ProductRules {
  /// The public id of a product, for example `prd_1`.
  static const id = TextRule(
    maxLength: 36,
    pattern: r'^prd_[a-z0-9]{1,32}$',
    patternName: 'product id',
    examples: ['prd_1'],
  );

  /// The name of a product: 1 to 120 characters.
  static const name = TextRule(minLength: 1, maxLength: 120, examples: ['Desk lamp']);

  /// The price of a product in cents: 0 or more.
  static const priceCents = Integer(min: 0, examples: [4500]);
}
// #enddocregion rules

// #docregion outgoing
/// A product in a response.
final class OutgoingProduct {
  /// Makes the product.
  const OutgoingProduct({required this.id, required this.name, required this.priceCents});

  /// The public id of the product.
  final String id;

  /// The name of the product.
  final String name;

  /// The price of the product in cents.
  final int priceCents;

  /// The contract of a product in a response.
  static const contract = Contract<OutgoingProduct>(
    name: 'OutgoingProduct',
    schema: ObjectRule(_read),
    toData: _toData,
  );

  static Checked<OutgoingProduct> _read(ObjectReader f) {
    final id = f.required('id', ProductRules.id);
    final name = f.required('name', ProductRules.name);
    final priceCents = f.required('priceCents', ProductRules.priceCents);
    return f.build(() => OutgoingProduct(id: id.value, name: name.value, priceCents: priceCents.value));
  }

  static Object? _toData(OutgoingProduct product) => {
    'id': product.id,
    'name': product.name,
    'priceCents': product.priceCents,
  };
}
// #enddocregion outgoing

// #docregion get
/// Reads the id of the product from the path.
Checked<String> _readGetProduct(RequestReader r) {
  final productId = r.path('productId', ProductRules.id);
  return r.build(() => productId.value);
}

/// `GET /products/:productId`: gets one product.
///
/// If there is no product with the id, the response is `404`.
const getProduct = Endpoint<String>.get(
  '/products/:productId',
  name: 'GetProduct',
  incoming: RequestContract(name: 'IncomingGetProduct', read: _readGetProduct),
  authentication: .none,
  description: 'Get one product.',
  responses: {200: ResponseSpec.of(OutgoingProduct.contract)},
  issues: {NotFound.info},
);
// #enddocregion get
