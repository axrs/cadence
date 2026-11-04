/// The incoming contract and the endpoint of `ListProducts`.
///
/// `ListProducts` shows pages with a cursor, sorts and filters. Compare it with `SearchProducts`, which gives one
/// result with no cursor. The handler is `ListProductsHandler` in `shop_service`.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../rules/money_rules.dart';
import '../rules/product_rules.dart';
import 'outgoing_product.dart';

/// The sorts of the product list. Each sort is a field of `OutgoingProduct`.
enum ListSort {
  /// By name. The query string value is `name`, or `-name` for Z to A.
  name,

  /// By the time of the last change. The query string value is `updatedAt`, or `-updatedAt` for the newest first.
  updatedAt,
}

/// The filters of the product list.
final class ProductFilter {
  /// Makes the filters.
  const ProductFilter({this.currency, this.name});

  /// `filter[currency]=EUR` or `filter[currency][in]=EUR,USD`: the currency of the price.
  final Filter<String>? currency;

  /// `filter[name][prefix]=Desk`: the start of the name. Upper and lower case are different.
  final Filter<String>? name;

  /// The filter set of the list.
  static const set = FilterSet<ProductFilter>('ProductFilter', _read);

  /// Reads the filters of the query. Each filter permits only the operators in its `ops`.
  static Checked<ProductFilter> _read(FilterReader f) {
    final currency = f.field('currency', MoneyRules.currency, ops: const {.eq, .in_});
    final name = f.field('name', ProductRules.name, ops: const {.prefix});
    return f.build(() => ProductFilter(currency: currency.value, name: name.value));
  }
}

/// A page of the published products.
final class IncomingListProducts {
  /// Makes the request.
  const IncomingListProducts({required this.page, required this.filter});

  /// `?limit=`, `?cursor=` and `?sort=`.
  final PageRequest<ListSort> page;

  /// `?filter[field][op]=`.
  final ProductFilter filter;

  /// The paging of the list: 20 products by default, 50 at most, the newest change first.
  static const paging = Paging<ListSort>.cursor(
    sorts: ListSort.values,
    defaultSort: '-updatedAt',
    tieBreaker: 'id',
    maxLimit: 50,
  );

  /// The contract of the request.
  static const contract = RequestContract<IncomingListProducts>(name: 'IncomingListProducts', read: _read);

  /// Reads the page, the sort and the filters of the query.
  static Checked<IncomingListProducts> _read(RequestReader r) {
    final page = r.page(paging);
    final filter = r.filters(ProductFilter.set);
    return r.build(() => IncomingListProducts(page: page.value, filter: filter.value));
  }
}

/// `GET /catalog`: a page of the published products, with a cursor to the next page.
///
/// The client sends the same `sort` and `filter` with the cursor. The `Link` header has the next and the previous
/// page.
final listProducts = Endpoint<IncomingListProducts>.get(
  '/catalog',
  name: 'ListProducts',
  incoming: IncomingListProducts.contract,
  authentication: .none,
  description: 'List the published products, a page at a time.',
  responses: {200: ResponseSpec.page(OutgoingProduct.contract)},
  // A client can ask for only some fields of each product, for example `?fields=id,name,price.amount`.
  fields: const FieldSelection.allow({'id', 'sku', 'name', 'description', 'price', 'price.amount', 'price.currency'}),
);
