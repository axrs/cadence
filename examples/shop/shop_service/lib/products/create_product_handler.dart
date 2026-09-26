/// The handler of `CreateProduct`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/shop_contracts.dart';

import '../shop_deps.dart';
import 'product.dart';
import 'product_responses.dart';
import 'product_store.dart';

/// Makes a product.
///
/// The handler does not throw:
///
/// - If the SKU is not free, the reply is `409` with `SkuTaken` at `/body/sku`.
/// - If the store fails, the reply has the issues of the store.
/// - Else the reply is `201` with the product, its URI in `Location`, and its `ETag`. The handler records
///   `ProductCreated`. The engine adds the event to the outbox in the same transaction as the product.
final class CreateProductHandler extends ActionHandler<IncomingCreateProduct> {
  /// Makes the handler with the store of the products.
  CreateProductHandler(this._products);

  final ProductStore _products;

  /// The route of `CreateProduct`.
  static const route = Route<IncomingCreateProduct, ShopDeps>.of(createProduct, _create);

  static CreateProductHandler _create(ShopDeps deps) => CreateProductHandler(deps.products);

  @override
  Future<Reply> handle(IncomingCreateProduct incoming, RequestContext ctx) async {
    final created = await _products.create(toNewProduct(incoming));
    return switch (created) {
      // The SKU is a field of the body, so the issue points to it.
      Fail(:final issues) when issues.first.kind is SkuTaken => Reply.fail(
        issues.first.kind,
        at: IssuePath.body / 'sku',
      ),
      Fail(:final issues) => Reply.reject(issues),
      Pass(value: final product) => _created(product, ctx),
    };
  }

  /// Records `ProductCreated`, and gives the `201` reply. The event goes out only if the request commits.
  static Reply _created(Product product, RequestContext ctx) {
    ctx.effects.record(toProductCreated(product));
    return Reply.created(
      OutgoingProduct.contract.of(toOutgoingProduct(product, include: const {})),
      location: Uri.parse('/products/${product.id.value}'),
      headers: const Headers.empty().add('etag', etagOf(product)),
    );
  }
}

/// Gives the event `ProductCreated` of a new [product].
ProductCreated toProductCreated(Product product) => ProductCreated(
  productId: product.id.value,
  sku: product.sku.value,
  name: product.name,
  status: switch (product.status) {
    ProductStatus.draft => EventProductStatus.draft,
    _ => EventProductStatus.published,
  },
);

/// Gives the fields of a new product from the [incoming] request.
NewProduct toNewProduct(IncomingCreateProduct incoming) => NewProduct(
  sku: Sku(incoming.sku),
  name: incoming.name,
  description: incoming.description,
  price: Money.decimal(incoming.price.amount, incoming.price.currency),
  supplierId: SupplierId(incoming.supplierId),
  status: switch (incoming.status) {
    IncomingProductStatus.draft => ProductStatus.draft,
    IncomingProductStatus.published => ProductStatus.published,
  },
);
