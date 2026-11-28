/// The handlers of the shop service.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '../contracts/products.dart';
import 'app.dart';
import 'effects.dart';
import 'product_store.dart';
import 'staff.dart';

/// Gives the [product] as the contract of a response.
OutgoingProduct _outgoing(Product product) =>
    OutgoingProduct(id: product.id, name: product.name, priceCents: product.priceCents);

// #docregion get
/// Loads a product by its id, for each handler of one product.
///
/// If the store fails, the lookup has the issues of the store. If there is no product with the id, the lookup is
/// missing, and the response is `404`.
Future<Lookup<Product>> _load(ProductStore products, String id) async => switch (await products.findById(id)) {
  Fail(:final issues) => Lookup.failed(issues),
  Pass(value: null) => Lookup.missing(kind: NotFound('product', id: id)),
  Pass(value: final product?) => Lookup.found(product),
};

/// Gives the `ETag` of the [product]: its id and its version.
String _etag(Product product) => '"${product.id}.${product.version}"';

/// Gives one product, with its `ETag`.
///
/// The engine calls [load], then compares `If-None-Match` with [etag]. If the tag is the same, the response is
/// `304`, and [handleFound] does not run. The handler does not throw.
final class GetProductHandler extends ResourceHandler<String, Product> {
  /// Makes the handler with the store of the products.
  const GetProductHandler(this._products);

  final ProductStore _products;

  /// The route of `GetProduct`. The factory takes the store from the dependencies.
  static const route = Route<String, ShopDeps>.of(getProduct, _create);

  static GetProductHandler _create(ShopDeps deps) => GetProductHandler(deps.products);

  @override
  Future<Lookup<Product>> load(String incoming, RequestContext ctx) => _load(_products, incoming);

  @override
  String etag(Product resource) => _etag(resource);

  @override
  Future<Reply> handleFound(String incoming, Product resource, RequestContext ctx) async =>
      Reply.ok(OutgoingProduct.contract.of(_outgoing(resource)));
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

// #docregion create
/// Creates a product.
///
/// The reply is `201` with the product and its `Location`. If the store gives an issue, for example
/// [ProductNameTaken], the reply has the issue. The handler does not throw.
final class CreateProductHandler extends ActionHandler<IncomingCreateProduct> {
  /// Makes the handler with the store of the products.
  const CreateProductHandler(this._products);

  final ProductStore _products;

  /// The route of `CreateProduct`.
  static const route = Route<IncomingCreateProduct, ShopDeps>.of(createProduct, _create);

  static CreateProductHandler _create(ShopDeps deps) => CreateProductHandler(deps.products);

  @override
  Future<Reply> handle(IncomingCreateProduct incoming, RequestContext ctx) async =>
      switch (await _products.create(name: incoming.name, priceCents: incoming.priceCents)) {
        Fail(:final issues) => Reply.reject(issues),
        Pass(value: final product) => _created(product, ctx),
      };

  /// Records the effect [ProductCreated], and gives the reply `201`.
  ///
  /// The handler records the effect. It does not send the message itself. The engine delivers the effect after the
  /// commit, so a request that rolls back sends no message.
  static Reply _created(Product product, RequestContext ctx) {
    ctx.effects.record(ProductCreated(product.id, product.name));
    return Reply.created(
      OutgoingProduct.contract.of(_outgoing(product)),
      location: Uri.parse('/products/${product.id}'),
    );
  }
}
// #enddocregion create

// #docregion list
/// Gives one page of the catalog. The engine signs the cursor of the next page. The handler does not throw.
final class ListProductsHandler extends ActionHandler<IncomingListProducts> {
  /// Makes the handler with the store of the products.
  const ListProductsHandler(this._products);

  final ProductStore _products;

  /// The route of `ListProducts`.
  static final route = Route<IncomingListProducts, ShopDeps>.of(listProducts, _create);

  static ListProductsHandler _create(ShopDeps deps) => ListProductsHandler(deps.products);

  @override
  Future<Reply> handle(IncomingListProducts incoming, RequestContext ctx) async => Reply.from(
    await _products.list(incoming.page),
    (page) => Reply.page(OutgoingProduct.contract, page.map(_outgoing)),
  );
}
// #enddocregion list

// #docregion update
/// Replaces the name and the price of a product.
///
/// The engine calls [load], then compares `If-Match` with [etag]. If there is no `If-Match`, the response is `428`.
/// If the tag is different, the response is `412`, and [handleFound] does not run. The handler does not throw.
final class UpdateProductHandler extends ResourceHandler<IncomingUpdateProduct, Product> {
  /// Makes the handler with the store of the products.
  const UpdateProductHandler(this._products);

  final ProductStore _products;

  /// The route of `UpdateProduct`.
  static const route = Route<IncomingUpdateProduct, ShopDeps>.of(updateProduct, _create);

  static UpdateProductHandler _create(ShopDeps deps) => UpdateProductHandler(deps.products);

  @override
  Future<Lookup<Product>> load(IncomingUpdateProduct incoming, RequestContext ctx) =>
      _load(_products, incoming.productId);

  @override
  String etag(Product resource) => _etag(resource);

  @override
  Future<Reply> handleFound(IncomingUpdateProduct incoming, Product resource, RequestContext ctx) async {
    final changed = Product(
      id: resource.id,
      name: incoming.name,
      priceCents: incoming.priceCents,
      version: resource.version + 1,
    );
    return switch (await _products.update(changed)) {
      Fail(:final issues) => Reply.reject(issues),
      Pass(value: final product) => Reply.ok(
        OutgoingProduct.contract.of(_outgoing(product)),
        headers: Headers.of({'etag': _etag(product)}),
      ),
    };
  }
}

/// Deletes a product. The request must have `If-Match` with the current tag. The handler does not throw.
final class DeleteProductHandler extends ResourceHandler<String, Product> {
  /// Makes the handler with the store of the products.
  const DeleteProductHandler(this._products);

  final ProductStore _products;

  /// The route of `DeleteProduct`.
  static const route = Route<String, ShopDeps>.of(deleteProduct, _create);

  static DeleteProductHandler _create(ShopDeps deps) => DeleteProductHandler(deps.products);

  // #docregion authorize
  /// Refuses a user who is not an admin with `403`. The engine calls this method before [load].
  @override
  Checked<void> ensureAuthorized(String incoming, RequestContext ctx) => switch (ctx.userAs<StaffUser>()) {
    Pass(value: StaffUser(role: StaffRole.admin)) => .ok,
    Pass() || Fail() => Fail(Issues.single(const Forbidden(permission: 'products.delete'))),
  };
  // #enddocregion authorize

  @override
  Future<Lookup<Product>> load(String incoming, RequestContext ctx) => _load(_products, incoming);

  @override
  String etag(Product resource) => _etag(resource);

  @override
  Future<Reply> handleFound(String incoming, Product resource, RequestContext ctx) async =>
      Reply.from(await _products.delete(resource), (_) => const Reply.noContent());
}
// #enddocregion update
