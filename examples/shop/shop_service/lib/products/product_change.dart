/// The steps that the handlers of a change of one product share: the load and the store of the product.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/shop_contracts.dart';

import '../shop_webhooks.dart';
import 'product.dart';
import 'product_responses.dart';
import 'product_store.dart';

/// Loads the product [id] for a change.
///
/// A product that does not exist gives `404`. A discontinued product gives `410`. A draft is found, because a staff
/// member can change it.
Future<Lookup<Product>> loadProductToChange(ProductStore products, String id) async =>
    switch (await products.findById(ProductId(id))) {
      Fail(:final issues) => Lookup.failed(issues),
      Pass(value: null) => Lookup.missing(kind: NotFound('product', id: id)),
      Pass(value: Product(status: ProductStatus.discontinued)) => Lookup.gone(kind: Gone('product', id: id)),
      Pass(value: final Product product) => Lookup.found(product),
    };

/// Stores the [changed] product, records `ProductChanged` for the [webhooks], and gives the reply with the product.
///
/// If the store fails, the reply rejects the request with the issues of the store.
Future<Reply> storeChangedProduct(
  ProductStore products,
  RequestContext ctx,
  Product changed, {
  ShopWebhooks? webhooks,
}) async {
  final updated = await products.update(changed);
  if (updated case Pass(value: final product)) recordProductChanged(ctx, product, webhooks);
  return switch (updated) {
    Fail(:final issues) => Reply.reject(issues),
    // The engine does not add validators to a `PUT` or a `PATCH`, because the loaded product is old now. Thus the
    // reply sets the validators of the new version.
    Pass(value: final product) => Reply.ok(
      OutgoingProduct.contract.of(toOutgoingProduct(product, include: const {})),
      headers: const Headers.empty()
          .add('etag', etagOf(product))
          .add('last-modified', formatHttpDate(product.updatedAt)),
    ),
  };
}
