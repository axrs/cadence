/// The incoming contract and the endpoint of `DeleteProduct`.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../rules/product_rules.dart';

/// A request to delete a product. It has no body.
final class IncomingDeleteProduct {
  /// Makes the request.
  const IncomingDeleteProduct({required this.productId});

  /// The public id of the product.
  final String productId;

  /// The contract of the request: the id in the path.
  static const contract = RequestContract<IncomingDeleteProduct>(
    name: 'IncomingDeleteProduct',
    read: _read,
    toRequest: _toRequest,
  );

  static Checked<IncomingDeleteProduct> _read(RequestReader r) {
    final productId = r.path('productId', ProductRules.id);
    return r.build(() => IncomingDeleteProduct(productId: productId()));
  }

  static ClientRequestParts _toRequest(IncomingDeleteProduct v) => ClientRequestParts(path: {'productId': v.productId});
}

/// `DELETE /products/:productId`: deletes a product.
///
/// The request must have `If-Match` with the current `ETag`, so a client cannot delete a version that it did not
/// see. If it has no `If-Match`, the response is `428`. If the tag is not current, the response is `412`. A `204`
/// tells that the product is deleted. After that, `GetProduct` gives `404`.
const deleteProduct = Endpoint<IncomingDeleteProduct>.delete(
  '/products/:productId',
  name: 'DeleteProduct',
  incoming: IncomingDeleteProduct.contract,
  authentication: Authentication.none,
  preconditions: Preconditions.ifMatchRequired,
  description: 'Delete a product.',
  responses: {204: ResponseSpec.empty()},
  issues: {NotFound.info, Gone.info, PreconditionFailed.info},
);
