/// The handler of `GetProduct`.
///
/// The endpoint and its contract are in `shop_contracts/lib/products/get_product.dart`. It is a resource handler:
/// the engine calls `load`, gives `304` if the client has the current `ETag`, and only then calls `handleFound`.
/// Read this handler first.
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
///
/// The `ETag` has the id and the version of the product. The engine compares it with `If-None-Match`, and gives
/// `304` if the client has the current version.
final class GetProductHandler extends ResourceHandler<IncomingGetProduct, Product> {
  /// Makes the handler with the store of the products.
  GetProductHandler(this._products);

  /// The products, in the transaction of the request.
  final ProductStore _products;

  /// The route of `GetProduct`.
  static const route = Route<IncomingGetProduct, ShopDeps>.of(getProduct, _create);

  /// Makes the handler for each request, with the dependencies of its unit of work.
  static GetProductHandler _create(ShopDeps deps) => GetProductHandler(deps.products);

  @override
  Future<Lookup<Product>> load(IncomingGetProduct incoming, RequestContext ctx) async =>
      switch (await _products.findById(ProductId(incoming.productId))) {
        Fail(:final issues) => Lookup.failed(issues),
        Pass(value: null) || Pass(value: Product(status: ProductStatus.draft)) => Lookup.missing(
          kind: NotFound('product', id: incoming.productId),
        ),
        Pass(value: Product(status: ProductStatus.discontinued)) => Lookup.gone(
          kind: Gone('product', id: incoming.productId),
        ),
        Pass(value: final Product product) => Lookup.found(product),
      };

  @override
  String etag(Product resource) => etagOf(resource);

  @override
  DateTime lastModified(Product resource) => resource.updatedAt;

  /// Writes the line `product.read` to the log, and gives the product.
  @override
  Future<Reply> handleFound(IncomingGetProduct incoming, Product resource, RequestContext ctx) async {
    ctx.logger.info('product.read', fields: {'productId': resource.id.value});
    return Reply.ok(OutgoingProduct.contract.of(toOutgoingProduct(resource, include: incoming.include)));
  }
}
