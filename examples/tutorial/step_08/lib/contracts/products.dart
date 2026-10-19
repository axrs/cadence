/// The public contracts of the products.
///
/// This file imports only `cadence_contract`. Thus a client can use it.
library;

import 'package:cadence_contract/cadence_contract.dart';

// #docregion rules
/// The rules of the fields of a product.
abstract final class ProductRules {
  /// The public id of a product, for example `prd_1`.
  static const id = TextRule(pattern: r'^prd_[a-z0-9]{1,32}$', patternName: 'product id', examples: ['prd_1']);

  /// The name of a product: 1 to 120 characters.
  static const name = TextRule(minLength: 1, maxLength: 120, examples: ['Desk lamp']);

  /// The price of a product in cents: 0 or more.
  static const priceCents = Integer(min: 0, examples: [4500]);
}
// #enddocregion rules

// #docregion outgoing
/// A product in a response.
final class OutgoingProduct {
  /// Makes the product.
  const OutgoingProduct({required this.id, required this.name, required this.priceCents});

  /// The public id of the product.
  final String id;

  /// The name of the product.
  final String name;

  /// The price of the product in cents.
  final int priceCents;

  /// The contract of a product in a response.
  static const contract = Contract<OutgoingProduct>(
    name: 'OutgoingProduct',
    schema: ObjectRule(_read),
    toData: _toData,
  );

  static Checked<OutgoingProduct> _read(ObjectReader f) {
    final id = f.required('id', ProductRules.id);
    final name = f.required('name', ProductRules.name);
    final priceCents = f.required('priceCents', ProductRules.priceCents);
    return f.build(() => OutgoingProduct(id: id(), name: name(), priceCents: priceCents()));
  }

  static Object? _toData(OutgoingProduct product) => {
    'id': product.id,
    'name': product.name,
    'priceCents': product.priceCents,
  };
}
// #enddocregion outgoing

// #docregion get
/// Reads the id of the product from the path.
Checked<String> _readGetProduct(RequestReader r) {
  final productId = r.path('productId', ProductRules.id);
  return r.build(() => productId());
}

/// `GET /products/:productId`: gets one product.
///
/// If there is no product with the id, the response is `404`.
const getProduct = Endpoint<String>.get(
  '/products/:productId',
  name: 'GetProduct',
  incoming: RequestContract(name: 'IncomingGetProduct', read: _readGetProduct),
  authentication: Authentication.none,
  description: 'Get one product.',
  responses: {
    200: ResponseSpec.of(OutgoingProduct.contract, headers: {'etag'}),
    304: ResponseSpec.empty(headers: {'etag'}),
  },
  issues: {NotFound.info},
);
// #enddocregion get

// #docregion search
/// A search for products. Each parameter is in the query string, and each one is optional.
final class IncomingSearchProducts {
  /// Makes the search.
  const IncomingSearchProducts({this.text, this.minPriceCents, this.maxPriceCents, this.limit = 20});

  /// `?q=`: a text that the name must contain. Upper and lower case are the same.
  final String? text;

  /// `?minPriceCents=`: the lowest price.
  final int? minPriceCents;

  /// `?maxPriceCents=`: the highest price.
  final int? maxPriceCents;

  /// `?limit=`: the maximum number of products, from 1 to 50. The default is 20.
  final int limit;

  /// The contract of the search.
  static const contract = RequestContract<IncomingSearchProducts>(name: 'IncomingSearchProducts', read: _read);

  /// The rule of `?q=`.
  static const textRule = TextRule(trim: true, minLength: 2, maxLength: 100);

  /// The rule of `?limit=`.
  static const limitRule = Integer(min: 1, max: 50);

  /// Reads each parameter. `build` gives the issues of all parameters together, not only the first issue.
  static Checked<IncomingSearchProducts> _read(RequestReader r) {
    final text = r.query('q', textRule);
    final minPriceCents = r.query('minPriceCents', ProductRules.priceCents);
    final maxPriceCents = r.query('maxPriceCents', ProductRules.priceCents);
    final limit = r.queryOr('limit', limitRule, 20);
    r.rejectUnknownQuery();
    return r.build(
      () => IncomingSearchProducts(
        text: text(),
        minPriceCents: minPriceCents(),
        maxPriceCents: maxPriceCents(),
        limit: limit(),
      ),
    );
  }
}

/// The result of a search: the products, by name.
final class OutgoingProductList {
  /// Makes the result.
  const OutgoingProductList(this.items);

  /// The products.
  final List<OutgoingProduct> items;

  /// The contract of a search result.
  static const contract = Contract<OutgoingProductList>(
    name: 'OutgoingProductList',
    schema: ObjectRule(_read),
    toData: _toData,
  );

  static Checked<OutgoingProductList> _read(ObjectReader f) {
    final items = f.required('items', Many(OutgoingProduct.contract.schema, maxItems: 50));
    return f.build(() => OutgoingProductList(items()));
  }

  static Object? _toData(OutgoingProductList list) => {
    'items': [for (final item in list.items) OutgoingProduct.contract.toData(item)],
  };
}

/// `GET /products`: searches the products.
///
/// If the request breaks a rule, the response is `422` with each issue.
const searchProducts = Endpoint<IncomingSearchProducts>.get(
  '/products',
  name: 'SearchProducts',
  incoming: IncomingSearchProducts.contract,
  authentication: Authentication.none,
  description: 'Search the products by name and price.',
  responses: {200: ResponseSpec.of(OutgoingProductList.contract)},
  issues: {Inconsistent.info},
);
// #enddocregion search

// #docregion create
/// The body of a request to create a product.
final class IncomingCreateProduct {
  /// Makes the request.
  const IncomingCreateProduct({required this.name, required this.priceCents});

  /// The name. It must be unique in the shop.
  final String name;

  /// The price in cents.
  final int priceCents;

  /// The contract of the request. The request must have a body.
  static const contract = RequestContract<IncomingCreateProduct>(
    name: 'IncomingCreateProduct',
    read: _read,
    body: BodyRule.required,
  );

  /// The rule of the body: a JSON object with the fields of a product.
  static const _body = ObjectRule<IncomingCreateProduct>(_readBody);

  static Checked<IncomingCreateProduct> _read(RequestReader r) {
    final body = r.body(_body);
    return r.build(() => body());
  }

  /// Reads the fields of the body. An issue of a field has its pointer, for example `/body/priceCents`.
  static Checked<IncomingCreateProduct> _readBody(ObjectReader f) {
    final name = f.required('name', ProductRules.name);
    final priceCents = f.required('priceCents', ProductRules.priceCents);
    return f.build(() => IncomingCreateProduct(name: name(), priceCents: priceCents()));
  }
}

/// An other product already has the name.
final class ProductNameTaken extends DomainIssue {
  /// Makes the issue for the [name].
  const ProductNameTaken(this.name);

  /// The public description of this kind: its code and its status.
  static const info = IssueInfo<ProductNameTaken>('shop.product_name_taken', status: 409);

  /// The name that is not free.
  final String name;

  @override
  IssueInfo<ProductNameTaken> get descriptor => info;

  @override
  Map<String, Object?> get params => {'name': name};
}

/// `POST /products`: creates a product.
///
/// The response is `201` with the product and its `Location`. If the name is taken, the response is `409`.
const createProduct = Endpoint<IncomingCreateProduct>.post(
  '/products',
  name: 'CreateProduct',
  incoming: IncomingCreateProduct.contract,
  authentication: Authentication.required,
  access: Access(scopes: {'products:write'}),
  // A client that sends the request again with the same key gets the first response again.
  idempotency: Idempotency.optional(),
  description: 'Create a product.',
  responses: {
    201: ResponseSpec.of(OutgoingProduct.contract, headers: {'location'}),
  },
  issues: {ProductNameTaken.info, Forbidden.info, IdempotencyKeyReused.info},
);
// #enddocregion create

// #docregion list
/// The sorts of the catalog.
enum ListSort {
  /// By name, A to Z.
  name,
}

/// A request for one page of the catalog.
final class IncomingListProducts {
  /// Makes the request.
  const IncomingListProducts(this.page);

  /// The page: the limit, the sort and the cursor of the page before.
  final PageRequest<ListSort> page;

  /// The paging rules: a cursor, a sort by name, and 50 products at most for each page.
  ///
  /// The id breaks a tie between two products with the same sort value. A page has no link to the page before.
  static const paging = Paging<ListSort>.cursor(
    sorts: ListSort.values,
    defaultSort: 'name',
    tieBreaker: 'id',
    maxLimit: 50,
    prev: false,
  );

  /// The contract of the request.
  static const contract = RequestContract<IncomingListProducts>(name: 'IncomingListProducts', read: _read);

  static Checked<IncomingListProducts> _read(RequestReader r) {
    final page = r.page(paging);
    return r.build(() => IncomingListProducts(page()));
  }
}

/// `GET /catalog`: lists the products, one page at a time.
///
/// The response has the products and the cursor of the next page, in the body and in the `Link` header.
final listProducts = Endpoint<IncomingListProducts>.get(
  '/catalog',
  name: 'ListProducts',
  incoming: IncomingListProducts.contract,
  authentication: Authentication.none,
  description: 'List the products, one page at a time.',
  responses: {200: ResponseSpec.page(OutgoingProduct.contract)},
);
// #enddocregion list

// #docregion update
/// A request to update a product: the id from the path, and the new fields from the body.
final class IncomingUpdateProduct {
  /// Makes the request.
  const IncomingUpdateProduct({required this.productId, required this.name, required this.priceCents});

  /// The id of the product.
  final String productId;

  /// The new name. It must be unique in the shop.
  final String name;

  /// The new price in cents.
  final int priceCents;

  /// The contract of the request. The request must have a body.
  static const contract = RequestContract<IncomingUpdateProduct>(
    name: 'IncomingUpdateProduct',
    read: _read,
    body: BodyRule.required,
  );

  static Checked<IncomingUpdateProduct> _read(RequestReader r) {
    final productId = r.path('productId', ProductRules.id);
    final body = r.body(IncomingCreateProduct._body);
    return r.build(
      () => IncomingUpdateProduct(productId: productId(), name: body().name, priceCents: body().priceCents),
    );
  }
}

/// `PUT /products/:productId`: replaces the name and the price of a product.
///
/// A `PUT` needs `If-Match` by default. If it has no `If-Match`, the response is `428`. If the tag is not current,
/// the response is `412`. Thus a client cannot overwrite a change that it did not see.
const updateProduct = Endpoint<IncomingUpdateProduct>.put(
  '/products/:productId',
  name: 'UpdateProduct',
  incoming: IncomingUpdateProduct.contract,
  authentication: Authentication.required,
  access: Access(scopes: {'products:write'}),
  description: 'Replace the name and the price of a product.',
  responses: {
    200: ResponseSpec.of(OutgoingProduct.contract, headers: {'etag'}),
  },
  issues: {NotFound.info, PreconditionFailed.info, ProductNameTaken.info, Forbidden.info},
);

/// `DELETE /products/:productId`: deletes a product. Only an admin can delete.
///
/// The request must have `If-Match` with the current tag. The response is `204`. After that, `GetProduct` gives
/// `404`.
const deleteProduct = Endpoint<String>.delete(
  '/products/:productId',
  name: 'DeleteProduct',
  incoming: RequestContract(name: 'IncomingDeleteProduct', read: _readGetProduct),
  authentication: Authentication.required,
  access: Access(scopes: {'products:write'}, permissions: {'products.delete'}),
  preconditions: Preconditions.ifMatchRequired,
  description: 'Delete a product.',
  responses: {204: ResponseSpec.empty()},
  issues: {NotFound.info, PreconditionFailed.info, Forbidden.info},
);
// #enddocregion update
