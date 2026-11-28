/// The handler of `UpdateProduct`.
///
/// The endpoint and its contract are in `shop_contracts/lib/products/update_product.dart`. It is a resource handler:
/// the engine calls `load`, checks `If-Match` against `etag`, and only then calls `handleFound`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/shop_contracts.dart';

import '../shop_deps.dart';
import '../shop_webhooks.dart';
import 'product.dart';
import 'product_access.dart';
import 'product_responses.dart';
import 'product_store.dart';

/// Replaces the fields of a product.
///
/// The engine does these checks before `handleFound`:
///
/// - If the request has no `If-Match`, the response is `428`.
/// - If the `If-Match` is not the current `ETag`, the response is `412`.
///
/// The handler does not throw:
///
/// - If there is no product, the reply is `404`. A draft is found, because the shop can change a draft.
/// - If the product is discontinued, the reply is `410`.
/// - `ensureAuthorizedFor` gives `403` with `Forbidden` if the role does not permit the change. See `ensureCanChange`.
/// - If an other request changed the product after `load`, the store gives `412`.
/// - Else the reply is `200` with the product and its new validators.
final class UpdateProductHandler extends ResourceHandler<IncomingUpdateProduct, Product> {
  /// Makes the handler with the store of the products.
  UpdateProductHandler(this._products, [this._webhooks]);

  /// The products, in the transaction of the request.
  final ProductStore _products;

  /// The webhooks of the shop, or `null`. The handler records `product.changed` for each changed product.
  final ShopWebhooks? _webhooks;

  /// The route of `UpdateProduct`.
  static const route = Route<IncomingUpdateProduct, ShopDeps>.of(updateProduct, _create);

  /// Makes the handler for each request, with the dependencies of its unit of work.
  static UpdateProductHandler _create(ShopDeps deps) => UpdateProductHandler(deps.products, deps.webhooks);

  @override
  Future<Lookup<Product>> load(IncomingUpdateProduct incoming, RequestContext ctx) async =>
      switch (await _products.findById(ProductId(incoming.productId))) {
        Fail(:final issues) => Lookup.failed(issues),
        Pass(value: null) => Lookup.missing(kind: NotFound('product', id: incoming.productId)),
        Pass(value: Product(status: ProductStatus.discontinued)) => Lookup.gone(
          kind: Gone('product', id: incoming.productId),
        ),
        Pass(value: final Product product) => Lookup.found(product),
      };

  @override
  Checked<void> ensureAuthorizedFor(IncomingUpdateProduct incoming, Product resource, RequestContext ctx) =>
      ensureCanChange(resource, ctx, next: applyUpdate(resource, incoming).status, statusAt: IssuePath.body / 'status');

  @override
  String etag(Product resource) => etagOf(resource);

  @override
  DateTime lastModified(Product resource) => resource.updatedAt;

  @override
  Future<Reply> handleFound(IncomingUpdateProduct incoming, Product resource, RequestContext ctx) async {
    final updated = await _products.update(applyUpdate(resource, incoming));
    if (updated case Pass(value: final product)) recordProductChanged(ctx, product, _webhooks);
    return switch (updated) {
      Fail(:final issues) => Reply.reject(issues),
      // The engine does not add validators to a `PUT`, because the loaded product is old now. Thus the reply sets the
      // validators of the new version.
      Pass(value: final product) => Reply.ok(
        OutgoingProduct.contract.of(toOutgoingProduct(product, include: const {})),
        headers: const Headers.empty()
            .add('etag', etagOf(product))
            .add('last-modified', formatHttpDate(product.updatedAt)),
      ),
    };
  }
}

/// Gives [product] with the fields of the [incoming] request. The version stays the same: the store adds one.
Product applyUpdate(Product product, IncomingUpdateProduct incoming) => Product(
  id: product.id,
  sku: product.sku,
  name: incoming.name,
  description: incoming.description,
  price: Money.decimal(incoming.price.amount, incoming.price.currency),
  costPrice: product.costPrice,
  supplierId: product.supplierId,
  status: switch (incoming.status) {
    .draft => .draft,
    .published => .published,
    .discontinued => .discontinued,
  },
  images: product.images,
  version: product.version,
  createdAt: product.createdAt,
  updatedAt: product.updatedAt,
);
