/// The incoming contract, the outgoing contract and the endpoint of `SearchProducts`.
///
/// The search shows the validation of query parameters: each parameter has a rule, and one `400` lists each bad
/// parameter. The handler is `SearchProductsHandler` in `shop_service`.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../rules/money_rules.dart';
import 'get_product.dart';
import 'outgoing_product.dart';

/// The sequence of the products in a search result.
enum ProductSort {
  /// By name, A to Z. The query string value is `name`.
  name,

  /// By price, low to high. The query string value is `price`.
  priceUp,

  /// By price, high to low. The query string value is `-price`.
  priceDown;

  /// The value of this sort in the query string.
  String get wire => switch (this) {
    name => 'name',
    priceUp => 'price',
    priceDown => '-price',
  };
}

/// A search for published products. Each parameter is in the query string, and each one is optional.
final class IncomingSearchProducts {
  /// Makes the search.
  const IncomingSearchProducts({
    this.text,
    this.minPrice,
    this.maxPrice,
    this.currency,
    this.sort = ProductSort.name,
    this.limit = 20,
    this.include = const {},
  });

  /// `?q=`: a text that the SKU, the name or the description must contain. Upper and lower case are the same.
  final String? text;

  /// `?minPrice=`: the lowest price, for example `10.00`. It needs [currency].
  final String? minPrice;

  /// `?maxPrice=`: the highest price, for example `99.99`. It needs [currency].
  final String? maxPrice;

  /// `?currency=`: only products with a price in this currency, for example `EUR`.
  final String? currency;

  /// `?sort=`: `name` (the default), `price` or `-price`.
  final ProductSort sort;

  /// `?limit=`: the maximum number of products, from 1 to 50. The default is 20.
  final int limit;

  /// `?include=`: the optional parts of each product, the same as for `GetProduct`.
  final Set<ProductInclude> include;

  /// The contract of the search. A parameter that the contract does not know is an issue.
  static const contract = RequestContract<IncomingSearchProducts>(
    name: 'IncomingSearchProducts',
    read: _read,
    toRequest: _toRequest,
  );

  /// The rule of `?q=`.
  static const textRule = TextRule(trim: true, minLength: 1, maxLength: 100);

  /// The rule of `?limit=`.
  static const limitRule = Integer(min: 1, max: 50);

  /// The rule of `?sort=`.
  static const sortRule = Choice(ProductSort.values, wire: _wire);

  /// Gives the name of the [sort] on the wire, for example `-price`.
  static String _wire(ProductSort sort) => sort.wire;

  /// Reads each parameter of the query. `build` gives each issue of all the parameters together.
  static Checked<IncomingSearchProducts> _read(RequestReader r) {
    final text = r.query('q', textRule);
    final minPrice = r.query('minPrice', MoneyRules.amount);
    final maxPrice = r.query('maxPrice', MoneyRules.amount);
    final currency = r.query('currency', MoneyRules.currency);
    final sort = r.queryOr('sort', sortRule, ProductSort.name);
    final limit = r.queryOr('limit', limitRule, 20);
    final include = r.queryOr('include', IncomingGetProduct.includeRule, const <ProductInclude>[]);
    r.rejectUnknownQuery();
    return r.build(
      () => IncomingSearchProducts(
        text: text.value,
        minPrice: minPrice.value,
        maxPrice: maxPrice.value,
        currency: currency.value,
        sort: sort.value,
        limit: limit.value,
        include: include.value.toSet(),
      ),
    );
  }

  /// Gives the parts of the request that a client sends for [v]. The test of the contract parses them again.
  static ClientRequestParts _toRequest(IncomingSearchProducts v) => ClientRequestParts(
    query: {
      'q': ?v.text,
      'minPrice': ?v.minPrice,
      'maxPrice': ?v.maxPrice,
      'currency': ?v.currency,
      if (v.sort != .name) 'sort': v.sort.wire,
      if (v.limit != 20) 'limit': '${v.limit}',
      if (v.include.isNotEmpty) 'include': v.include.map((part) => part.name).join(','),
    },
  );
}

/// The result of a search: the products, in the sequence of the sort.
final class OutgoingProductList {
  /// Makes the result.
  const OutgoingProductList({required this.items});

  /// The products. The list has a maximum of 50 products.
  final List<OutgoingProduct> items;

  /// The contract of a search result.
  static const contract = Contract<OutgoingProductList>(
    name: 'OutgoingProductList',
    schema: ObjectRule(_read),
    toData: _toData,
  );

  /// Reads the result from its Data, for example in a client or a test.
  static Checked<OutgoingProductList> _read(ObjectReader f) {
    final items = f.required('items', Many(OutgoingProduct.contract.schema, maxItems: 50));
    return f.build(() => OutgoingProductList(items: items.value));
  }

  /// Gives the Data of the result. The codec of the response encodes it.
  static Object? _toData(OutgoingProductList l) => {'items': l.items.map(OutgoingProduct.contract.toData).toList()};
}

/// `GET /products`: searches the published products.
///
/// The contract checks each parameter, and a `400` lists all bad parameters at once. The handler then checks the
/// rules that use two parameters: a price needs a currency, and `minPrice` must not be more than `maxPrice`. The
/// result has no cursor. It has a maximum of `limit` products.
const searchProducts = Endpoint<IncomingSearchProducts>.get(
  '/products',
  name: 'SearchProducts',
  incoming: IncomingSearchProducts.contract,
  authentication: .none,
  description: 'Search the published products.',
  responses: {200: ResponseSpec.of(OutgoingProductList.contract)},
  issues: {Inconsistent.info},
);
