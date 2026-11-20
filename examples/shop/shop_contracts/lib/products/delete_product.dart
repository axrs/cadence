/// The incoming contract and the endpoint of `DeleteProduct`.
///
/// The endpoint shows a required `If-Match`. The handler is `DeleteProductHandler` in `shop_service`.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../rules/product_rules.dart';

part 'delete_product.g.dart';

/// A request to delete a product. It has no body.
@IncomingRequest(name: 'IncomingDeleteProduct')
final class IncomingDeleteProduct {
  /// Makes the request.
  const IncomingDeleteProduct({required this.productId});

  /// The public id of the product.
  @Path('productId')
  @Rule(ProductRules.id)
  final String productId;

  /// The contract of the request: the id in the path.
  static const contract = _$IncomingDeleteProductContract;
}

/// `DELETE /products/:productId`: deletes a product.
///
/// The request must have `If-Match` with the current `ETag`, so a client cannot delete a version that it did not
/// see. If it has no `If-Match`, the response is `428`. If the tag is not current, the response is `412`. A `204`
/// tells that the product is deleted. After that, `GetProduct` gives `404`.
///
/// The caller must be catalog staff with the scope `products:write`. The role must permit `products.create`, and
/// `products.publish` for a published product. Else the response is `403` with `Forbidden`.
const deleteProduct = Endpoint<IncomingDeleteProduct>.delete(
  '/products/:productId',
  name: 'DeleteProduct',
  incoming: IncomingDeleteProduct.contract,
  authentication: .required,
  access: Access(scopes: {'products:write'}, permissions: {'products.create', 'products.publish'}),
  preconditions: .ifMatchRequired,
  description: 'Delete a product.',
  responses: {204: ResponseSpec.empty()},
  issues: {NotFound.info, Gone.info, PreconditionFailed.info, Forbidden.info},
);
