/// The incoming contract and the endpoint of `GetProduct`.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'package:shop_contracts/products/outgoing_product.dart';
import 'package:shop_contracts/rules/product_rules.dart';

/// The optional parts of a product that a client can ask for with `?include=`.
enum ProductInclude {
  /// The images of the product.
  images,

  /// The availability of the product.
  availability,
}

/// A request for one product.
final class IncomingGetProduct {
  /// Makes the request.
  const IncomingGetProduct({required this.productId, this.include = const {}});

  /// The public id of the product. The service changes it into its own id type.
  final String productId;

  /// The optional parts to include in the response.
  final Set<ProductInclude> include;

  /// The contract of the request. It has no body.
  static const contract = RequestContract<IncomingGetProduct>(
    name: 'IncomingGetProduct',
    read: _read,
    toRequest: _toRequest,
  );

  /// The rule of `?include=`: a list of names with a comma between them, each name one time only.
  static const includeRule = Many(Choice(ProductInclude.values), unique: true, csv: true);

  static Checked<IncomingGetProduct> _read(RequestReader r) {
    final productId = r.path('productId', ProductRules.id);
    final include = r.queryOr('include', includeRule, const <ProductInclude>[]);
    return r.build(() => IncomingGetProduct(productId: productId(), include: include().toSet()));
  }

  static ClientRequestParts _toRequest(IncomingGetProduct v) => ClientRequestParts(
    path: {'productId': v.productId},
    query: {
      if (v.include.isNotEmpty) 'include': v.include.map((part) => part.name).join(','),
    },
  );

  @override
  bool operator ==(Object other) =>
      other is IncomingGetProduct &&
      other.productId == productId &&
      other.include.length == include.length &&
      other.include.containsAll(include);

  @override
  int get hashCode => Object.hash(productId, Object.hashAllUnordered(include));

  @override
  String toString() => 'IncomingGetProduct($productId, include: ${include.map((part) => part.name).join(',')})';
}

/// `GET /products/:productId`: gets one published product.
///
/// The declaration gives the documented issues: `400` for validation, `406`, `500`, `503` and `504`. The handler
/// adds `404` for a missing product or a draft, and `410` for a discontinued product. A `200` has the `ETag` and
/// the `Last-Modified` headers. If the client has the current version, the response is `304` with no body.
const getProduct = Endpoint<IncomingGetProduct>.get(
  '/products/:productId',
  name: 'GetProduct',
  incoming: IncomingGetProduct.contract,
  authentication: Authentication.none,
  description: 'Fetch one published product.',
  responses: {200: ResponseSpec.of(OutgoingProduct.contract), 304: ResponseSpec.empty()},
  issues: {NotFound.info, Gone.info},
);
