/// The handler of `ExportProducts`.
library;

import 'package:cadence/cadence.dart';
import 'package:shop_contracts/shop_contracts.dart';

import '../shop_deps.dart';
import 'product.dart';
import 'product_store.dart';

/// Gives each product, also the drafts and the discontinued products.
///
/// The route uses `WorkScope.none`. The engine does not begin a transaction for the request. The handler gets the
/// stores of `ShopDeps.unbound`, so it reads the committed rows. Use this scope for a long read that must not hold a
/// transaction, for example an export or a report. Do not write in such a route, because no rollback can drop the
/// write.
final class ExportProductsHandler extends ActionHandler<IncomingExportProducts> {
  /// Makes the handler with the store of the products.
  ExportProductsHandler(this._products);

  final ProductStore _products;

  /// The route of `ExportProducts`, with no work for the request.
  static const route = Route<IncomingExportProducts, ShopDeps>.of(
    exportProducts,
    _create,
    work: WorkOptions(scope: WorkScope.none),
  );

  static ExportProductsHandler _create(ShopDeps deps) => ExportProductsHandler(deps.products);

  @override
  Future<Reply> handle(IncomingExportProducts incoming, RequestContext ctx) async => Reply.from(
    await _products.all(),
    (products) => Reply.ok(
      OutgoingProductExport.contract.of(
        OutgoingProductExport(items: [for (final product in products) toOutgoingExportedProduct(product)]),
      ),
    ),
  );
}

/// Gives the product in the form of an export: with its state and its version, and with no cost price.
OutgoingExportedProduct toOutgoingExportedProduct(Product product) => OutgoingExportedProduct(
  id: product.id.value,
  sku: product.sku.value,
  name: product.name,
  status: OutgoingProductStatus.values.byName(product.status.name),
  price: OutgoingMoney(amount: product.price.toDecimalString(), currency: product.price.currency),
  version: product.version,
  updatedAt: product.updatedAt,
);
