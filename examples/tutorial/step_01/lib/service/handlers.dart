/// The handlers of the shop service.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '../contracts/products.dart';
import 'app.dart';
import 'product_store.dart';

/// Gives the [product] as the contract of a response.
OutgoingProduct _outgoing(Product product) =>
    OutgoingProduct(id: product.id, name: product.name, priceCents: product.priceCents);

// #docregion get
/// Gives one product.
///
/// If the store fails, the reply has the issues of the store. If there is no product with the id, the reply is
/// `404`. The handler does not throw.
final class GetProductHandler extends ActionHandler<String> {
  /// Makes the handler with the store of the products.
  const GetProductHandler(this._products);

  final ProductStore _products;

  /// The route of `GetProduct`. The factory takes the store from the dependencies.
  static const route = Route<String, ShopDeps>.of(getProduct, _create);

  static GetProductHandler _create(ShopDeps deps) => GetProductHandler(deps.products);

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (await _products.findById(incoming)) {
    Fail(:final issues) => Reply.reject(issues),
    Pass(value: null) => Reply.fail(NotFound('product', id: incoming)),
    Pass(value: final product?) => Reply.ok(OutgoingProduct.contract.of(_outgoing(product))),
  };
}
// #enddocregion get
