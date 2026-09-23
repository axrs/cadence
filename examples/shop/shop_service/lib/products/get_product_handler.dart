/// The handler of `GetProduct`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/shop_contracts.dart';

import '../shop_deps.dart';
import 'product.dart';
import 'product_responses.dart';
import 'product_store.dart';

/// Gives one published product.
///
/// The handler does not throw:
///
/// - If the store fails, the reply has the issues of the store. An internal issue gives `500`.
/// - If there is no product, or the product is a draft, the reply is `404`.
/// - If the product is discontinued, the reply is `410`.
final class GetProductHandler extends ActionHandler<IncomingGetProduct> {
  /// Makes the handler with the store of the products.
  GetProductHandler(this._products);

  final ProductStore _products;

  /// The route of `GetProduct`.
  static const route = Route<IncomingGetProduct, ShopDeps>.of(getProduct, _create);

  static GetProductHandler _create(ShopDeps deps) => GetProductHandler(deps.products);

  @override
  Future<Reply> handle(IncomingGetProduct incoming, RequestContext ctx) async =>
      switch (await _products.findById(ProductId(incoming.productId))) {
        Fail(:final issues) => Reply.reject(issues),
        Pass(value: null) ||
        Pass(value: Product(status: ProductStatus.draft)) => Reply.fail(NotFound('product', incoming.productId)),
        Pass(value: Product(status: ProductStatus.discontinued)) => Reply.fail(Gone('product', incoming.productId)),
        Pass(value: final Product product) => Reply.ok(
          OutgoingProduct.contract.of(toOutgoingProduct(product, include: incoming.include)),
        ),
      };
}
