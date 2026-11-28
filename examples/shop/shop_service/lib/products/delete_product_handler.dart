/// The handler of `DeleteProduct`.
///
/// The endpoint and its contract are in `shop_contracts/lib/products/delete_product.dart`. It is a resource handler:
/// the engine calls `load`, checks `If-Match` against `etag`, and only then calls `handleFound`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/shop_contracts.dart';

import '../shop_deps.dart';
import 'product.dart';
import 'product_access.dart';
import 'product_responses.dart';
import 'product_store.dart';

/// Deletes a product.
///
/// The engine checks `If-Match` against [etag] before `handleFound`: no `If-Match` gives `428`, and an old tag gives
/// `412`. The handler does not throw:
///
/// - If there is no product, the reply is `404`. A draft is found, so the shop can delete a draft.
/// - If the product is discontinued, the reply is `410`.
/// - `ensureAuthorizedFor` gives `403` with `Forbidden` if the role does not permit the change. See `ensureCanChange`.
/// - If an other request changed the product after `load`, the store gives `412`.
/// - Else the reply is `204`.
final class DeleteProductHandler extends ResourceHandler<IncomingDeleteProduct, Product> {
  /// Makes the handler with the store of the products.
  DeleteProductHandler(this._products);

  /// The products, in the transaction of the request.
  final ProductStore _products;

  /// The route of `DeleteProduct`.
  static const route = Route<IncomingDeleteProduct, ShopDeps>.of(deleteProduct, _create);

  /// Makes the handler for each request, with the dependencies of its unit of work.
  static DeleteProductHandler _create(ShopDeps deps) => DeleteProductHandler(deps.products);

  @override
  Future<Lookup<Product>> load(IncomingDeleteProduct incoming, RequestContext ctx) async =>
      switch (await _products.findById(ProductId(incoming.productId))) {
        Fail(:final issues) => Lookup.failed(issues),
        Pass(value: null) => Lookup.missing(kind: NotFound('product', id: incoming.productId)),
        Pass(value: Product(status: ProductStatus.discontinued)) => Lookup.gone(
          kind: Gone('product', id: incoming.productId),
        ),
        Pass(value: final Product product) => Lookup.found(product),
      };

  @override
  Checked<void> ensureAuthorizedFor(IncomingDeleteProduct incoming, Product resource, RequestContext ctx) =>
      ensureCanChange(resource, ctx);

  @override
  String etag(Product resource) => etagOf(resource);

  @override
  DateTime lastModified(Product resource) => resource.updatedAt;

  @override
  Future<Reply> handleFound(IncomingDeleteProduct incoming, Product resource, RequestContext ctx) async =>
      Reply.from(await _products.delete(resource), (_) => const Reply.noContent());
}
