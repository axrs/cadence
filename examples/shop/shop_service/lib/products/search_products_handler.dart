/// The handler of `SearchProducts`.
///
/// The endpoint and its contract are in `shop_contracts/lib/products/search_products.dart`. The contract checks each
/// parameter alone. The handler checks the rules that use two parameters.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/shop_contracts.dart';

import '../shop_deps.dart';
import 'product.dart';
import 'product_responses.dart';
import 'product_store.dart';

/// Searches the published products.
///
/// The contract already checked each parameter alone. The handler checks the rules that use two parameters, and
/// gives all issues of these rules at once:
///
/// - `minPrice` and `maxPrice` need `currency`. A price in an unknown currency cannot be compared.
/// - `minPrice` must not be more than `maxPrice`.
///
/// A failed rule gives `400` with `Inconsistent`. Else the reply is `200` with the products.
final class SearchProductsHandler extends ActionHandler<IncomingSearchProducts> {
  /// Makes the handler with the store of the products.
  SearchProductsHandler(this._products);

  /// The products, in the transaction of the request.
  final ProductStore _products;

  /// The route of `SearchProducts`.
  static const route = Route<IncomingSearchProducts, ShopDeps>.of(searchProducts, _create);

  /// Makes the handler for each request, with the dependencies of its unit of work.
  static SearchProductsHandler _create(ShopDeps deps) => SearchProductsHandler(deps.products);

  @override
  Future<Reply> handle(IncomingSearchProducts incoming, RequestContext ctx) async {
    final ProductSearch search;
    switch (toProductSearch(incoming)) {
      case Fail(:final issues):
        return Reply.reject(issues);
      case Pass(:final value):
        search = value;
    }
    final found = await _products.search(search);
    return Reply.from(
      found,
      (products) => Reply.ok(
        OutgoingProductList.contract.of(
          OutgoingProductList(
            items: [for (final product in products) toOutgoingProduct(product, include: incoming.include)],
          ),
        ),
      ),
    );
  }
}

/// Gives the search for the store from the [incoming] request, or a `Fail` with each rule that the request breaks.
Checked<ProductSearch> toProductSearch(IncomingSearchProducts incoming) {
  final issues = <Issue>[];
  final currency = incoming.currency;
  for (final (name, value) in [('minPrice', incoming.minPrice), ('maxPrice', incoming.maxPrice)]) {
    if (value != null && currency == null) {
      issues.add(Issue(Inconsistent([name, 'currency'], 'price_needs_currency'), at: IssuePath.query / name));
    }
  }
  final min = incoming.minPrice == null ? null : Money.decimal(incoming.minPrice!, currency ?? '');
  final max = incoming.maxPrice == null ? null : Money.decimal(incoming.maxPrice!, currency ?? '');
  if (min != null && max != null && min.minor > max.minor) {
    issues.add(
      Issue(const Inconsistent(['minPrice', 'maxPrice'], 'min_not_above_max'), at: IssuePath.query / 'minPrice'),
    );
  }
  if (issues.isNotEmpty) return Fail(Issues.of(issues.first, issues.skip(1)));
  return Pass(
    ProductSearch(
      text: incoming.text,
      minPrice: min,
      maxPrice: max,
      currency: currency,
      sort: incoming.sort,
      limit: incoming.limit,
    ),
  );
}
