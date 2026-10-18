/// The handler of `CreateProduct`.
///
/// The endpoint and its contract are in `shop_contracts/lib/products/create_product.dart`. The handler checks the
/// rules of `product_draft_rules.dart`, adds the product with the `ProductStore`, and records `ProductCreated`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/shop_contracts.dart';

import '../shop_deps.dart';
import '../staff.dart';
import 'product.dart';
import 'product_draft_rules.dart';
import 'product_responses.dart';
import 'product_store.dart';
import 'supplier_store.dart';

/// Makes a product.
///
/// The handler does not throw:
///
/// - `ensureAuthorized` gives `403` with `Forbidden` if the role of the caller does not permit `products.create`.
///   For a published product, the role must also permit `products.publish`. That issue is at `/body/status`.
/// - The handler reads the supplier and the owner of the SKU at the same time. If a store fails, the reply has the
///   issues of the store.
/// - `ProductDraftRules` checks the request. If a rule fails, the reply has all the issues of the rules.
/// - If an other request took the SKU after the check, the store gives `SkuTaken`. The reply is `409` at `/body/sku`.
/// - Else the reply is `201` with the product and its images, its URI in `Location`, and its `ETag`. The handler
///   records `ProductCreated`. The engine adds the event to the outbox in the same transaction as the product.
final class CreateProductHandler extends ActionHandler<IncomingCreateProduct> {
  /// Makes the handler with the stores of the products and the suppliers.
  CreateProductHandler(this._products, this._suppliers);

  /// The products, in the transaction of the request.
  final ProductStore _products;

  /// The suppliers. They do not change, so they need no transaction.
  final SupplierStore _suppliers;

  /// The route of `CreateProduct`.
  static const route = Route<IncomingCreateProduct, ShopDeps>.of(createProduct, _create);

  /// Makes the handler for each request, with the dependencies of its unit of work.
  static CreateProductHandler _create(ShopDeps deps) => CreateProductHandler(deps.products, deps.suppliers);

  @override
  Checked<void> ensureAuthorized(IncomingCreateProduct incoming, RequestContext ctx) {
    final StaffUser staff;
    switch (ctx.userAs<StaffUser>()) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        staff = value;
    }
    final issues = [
      if (!staff.can(CatalogPermission.productsCreate)) Issue(const Forbidden(permission: 'products.create')),
      if (incoming.status == IncomingProductStatus.published && !staff.can(CatalogPermission.productsPublish))
        Issue(
          const Forbidden(permission: 'products.publish'),
          at: IssuePath.body / 'status',
          hint: const Expected('the status "draft"'),
        ),
    ];
    return issues.isEmpty ? Checked.ok : Fail(Issues.of(issues.first, issues.skip(1)));
  }

  @override
  Future<Reply> handle(IncomingCreateProduct incoming, RequestContext ctx) async {
    // The two reads do not depend on each other, so they run at the same time. A store does not throw.
    final (supplier, skuOwner) = await (
      _suppliers.findById(SupplierId(incoming.supplierId)),
      _products.findIdBySku(Sku(incoming.sku)),
    ).wait;
    final NewProduct product;
    switch ((supplier, skuOwner)) {
      case (Fail(:final issues), _) || (_, Fail(:final issues)):
        return Reply.reject(issues);
      case (Pass(value: final supplier), Pass(value: final owner)):
        switch (ProductDraftRules.check(incoming, supplier: supplier, skuOwner: owner)) {
          case Fail(:final issues):
            return Reply.reject(issues);
          case Pass(:final value):
            product = value;
        }
    }
    ctx.note('product.status', product.status.name);
    return switch (await _products.create(product)) {
      // An other request took the SKU after the check. The SKU is a field of the body, so the issue points to it.
      Fail(:final issues) when issues.first.kind is SkuTaken => Reply.fail(
        issues.first.kind,
        at: IssuePath.body / 'sku',
      ),
      Fail(:final issues) => Reply.reject(issues),
      Pass(value: final product) => _created(product, ctx),
    };
  }

  /// Records `ProductCreated`, writes the line `product.created` to the log, and gives the `201` reply. The event
  /// goes out only if the request commits.
  static Reply _created(Product product, RequestContext ctx) {
    ctx.effects.record(toProductCreated(product));
    ctx.logger.info('product.created', {'productId': product.id.value, 'status': product.status.name});
    return Reply.created(
      OutgoingProduct.contract.of(toOutgoingProduct(product, include: const {ProductInclude.images})),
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
