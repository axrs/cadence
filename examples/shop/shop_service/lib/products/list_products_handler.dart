/// The handler of `ListProducts`.
///
/// The endpoint and its contract are in `shop_contracts/lib/products/list_products.dart`. The store gives one page,
/// and the engine signs the cursor of the next page.
library;

import 'package:cadence/cadence.dart';
import 'package:shop_contracts/shop_contracts.dart';

import '../shop_deps.dart';
import 'product_responses.dart';
import 'product_store.dart';

/// Gives a page of the published products.
///
/// The contract already read the limit, the sort, the filters and the verified cursor. The store gives the page,
/// and the engine signs the cursors of the next and the previous page.
final class ListProductsHandler extends ActionHandler<IncomingListProducts> {
  /// Makes the handler with the store of the products.
  ListProductsHandler(this._products);

  /// The products, in the transaction of the request.
  final ProductStore _products;

  /// The route of `ListProducts`.
  static final route = Route<IncomingListProducts, ShopDeps>.of(listProducts, _create);

  /// Makes the handler for each request, with the dependencies of its unit of work.
  static ListProductsHandler _create(ShopDeps deps) => ListProductsHandler(deps.products);

  @override
  Future<Reply> handle(IncomingListProducts incoming, RequestContext ctx) async => Reply.from(
    await _products.list(incoming.page, incoming.filter),
    (page) =>
        Reply.page(OutgoingProduct.contract, page.map((product) => toOutgoingProduct(product, include: const {}))),
  );
}
