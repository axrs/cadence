/// The handler of `PatchProduct`.
///
/// The endpoint and its contract are in `shop_contracts/lib/products/incoming_patch_product.dart`. It is a resource handler:
/// the engine calls `load`, checks an `If-Match` if the request has one, and only then calls `handleFound`.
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

/// Changes the fields of a product that the merge patch names.
///
/// The handler does not throw:
///
/// - If there is no product, the reply is `404`. A draft is found, because the shop can change a draft.
/// - If the product is discontinued, the reply is `410`.
/// - Else the reply is `200` with the product and its new validators.
final class PatchProductHandler extends ResourceHandler<IncomingPatchProduct, Product> {
  /// Makes the handler with the store of the products.
  const PatchProductHandler(this._products, [this._webhooks]);

  /// The products, in the transaction of the request.
  final ProductStore _products;

  /// The webhooks of the shop, or `null`. The handler records `product.changed` for each changed product.
  final ShopWebhooks? _webhooks;

  /// The route of `PatchProduct`.
  static const route = Route<IncomingPatchProduct, ShopDeps>.of(IncomingPatchProduct.endpoint, _create);

  /// Makes the handler for each request, with the dependencies of its unit of work.
  static PatchProductHandler _create(ShopDeps deps) => .new(deps.products, deps.webhooks);

  @override
  Future<Lookup<Product>> load(IncomingPatchProduct incoming, RequestContext ctx) async =>
      switch (await _products.findById(ProductId(incoming.productId))) {
        Fail(:final issues) => Lookup.failed(issues),
        Pass(value: null) => Lookup.missing(kind: NotFound('product', id: incoming.productId)),
        Pass(value: Product(status: ProductStatus.discontinued)) => Lookup.gone(
          kind: Gone('product', id: incoming.productId),
        ),
        Pass(value: final Product product) => Lookup.found(product),
      };

  @override
  Checked<void> ensureAuthorizedFor(IncomingPatchProduct incoming, Product resource, RequestContext ctx) =>
      ensureCanChange(resource, ctx);

  @override
  String etag(Product resource) => etagOf(resource);

  @override
  DateTime lastModified(Product resource) => resource.updatedAt;

  @override
  Future<Reply> handleFound(IncomingPatchProduct incoming, Product resource, RequestContext ctx) async {
    final updated = await _products.update(applyPatch(resource, incoming));
    if (updated case Pass(value: final product)) recordProductChanged(ctx, product, _webhooks);
    return switch (updated) {
      Fail(:final issues) => Reply.reject(issues),
      // The loaded product is old now. Thus the reply sets the validators of the new version.
      Pass(value: final product) => Reply.ok(
        OutgoingProduct.contract.of(toOutgoingProduct(product, include: const {})),
        headers: const Headers.empty()
            .add('etag', etagOf(product))
            .add('last-modified', formatHttpDate(product.updatedAt)),
      ),
    };
  }
}

/// Gives [product] with the changes of the [incoming] patch. A field that the patch does not name keeps its value.
Product applyPatch(Product product, IncomingPatchProduct incoming) => .new(
  id: product.id,
  sku: product.sku,
  // The contract does not let a client clear the name.
  name: incoming.name.valueOr(product.name) ?? product.name,
  description: incoming.description.valueOr(product.description),
  price: incoming.price.fold(
    absent: () => product.price,
    cleared: () => product.price,
    set: (price) => .decimal(price.amount, price.currency),
  ),
  costPrice: product.costPrice,
  supplierId: product.supplierId,
  status: product.status,
  images: product.images,
  version: product.version,
  createdAt: product.createdAt,
  updatedAt: product.updatedAt,
);
