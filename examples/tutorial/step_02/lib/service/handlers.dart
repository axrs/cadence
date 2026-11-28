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

// #docregion search
/// Searches the products.
///
/// The contract checks each parameter alone. The handler checks the parameters together: the lowest price must not
/// be more than the highest price. The handler does not throw.
final class SearchProductsHandler extends ActionHandler<IncomingSearchProducts> {
  /// Makes the handler with the store of the products.
  const SearchProductsHandler(this._products);

  final ProductStore _products;

  /// The route of `SearchProducts`.
  static const route = Route<IncomingSearchProducts, ShopDeps>.of(searchProducts, _create);

  static SearchProductsHandler _create(ShopDeps deps) => SearchProductsHandler(deps.products);

  @override
  Future<Reply> handle(IncomingSearchProducts incoming, RequestContext ctx) async {
    if ((incoming.minPriceCents, incoming.maxPriceCents) case (final min?, final max?) when min > max) {
      return Reply.reject(
        Issues.single(
          const Inconsistent(['minPriceCents', 'maxPriceCents'], 'min_above_max'),
          at: IssuePath.query / 'minPriceCents',
        ),
      );
    }
    final search = (
      text: incoming.text,
      minPriceCents: incoming.minPriceCents,
      maxPriceCents: incoming.maxPriceCents,
      limit: incoming.limit,
    );
    return switch (await _products.search(search)) {
      Fail(:final issues) => Reply.reject(issues),
      Pass(value: final products) => Reply.ok(
        OutgoingProductList.contract.of(OutgoingProductList([for (final product in products) _outgoing(product)])),
      ),
    };
  }
}
// #enddocregion search
