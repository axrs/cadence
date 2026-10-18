/// The domain rules of a new product. They use no HTTP and no I/O.
///
/// `CreateProductHandler` calls them. A test can call them directly, with no app.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/shop_contracts.dart';

import 'product.dart';
import 'product_store.dart';

/// A supplier, as the rules of a new product see it.
final class Supplier {
  /// Makes the supplier [id]. If [active] is `false`, a new product cannot use the supplier.
  const Supplier(this.id, {this.active = true});

  /// The id.
  final SupplierId id;

  /// Whether the supplier is active.
  final bool active;
}

/// The rules that a new product must obey. The rules are pure, so a test can call them with no store.
abstract final class ProductDraftRules {
  /// Checks the [incoming] request, and gives the fields of the new product.
  ///
  /// Give the [supplier] that has the id of the request, or `null` if there is none. Give the [skuOwner]: the
  /// product that has the SKU of the request, or `null` if the SKU is free.
  ///
  /// Each rule runs, so the result has all the issues together. The status of the result is the status of the
  /// issues: a `400` comes before a `409`. The rules are:
  ///
  /// 1. The supplier must exist (`UnknownSupplier`) and be active (`SupplierInactive`), at `/body/supplierId`.
  /// 2. The SKU must be free (`SkuTaken`), at `/body/sku`.
  /// 3. A published product must have one image or more (`PublishRequiresImage`), at `/body/images`.
  static Checked<NewProduct> check(
    IncomingCreateProduct incoming, {
    required Supplier? supplier,
    required ProductId? skuOwner,
  }) {
    final issues = [
      ?_supplier(incoming.supplierId, supplier),
      if (skuOwner != null) Issue(SkuTaken(incoming.sku), at: IssuePath.body / 'sku'),
      ?publishable(incoming.status, incoming.images.length),
    ];
    if (issues.isNotEmpty) return Fail(Issues.of(issues.first, issues.skip(1)));
    return Pass(
      NewProduct(
        sku: Sku(incoming.sku),
        name: incoming.name,
        description: incoming.description,
        price: Money.decimal(incoming.price.amount, incoming.price.currency),
        supplierId: SupplierId(incoming.supplierId),
        status: switch (incoming.status) {
          IncomingProductStatus.draft => ProductStatus.draft,
          IncomingProductStatus.published => ProductStatus.published,
        },
        images: [for (final image in incoming.images) ProductImage(url: image.url, alt: image.alt)],
      ),
    );
  }

  /// The issue of a product with the [status] and [images] images, or `null` if it can have that status.
  ///
  /// A published product needs one image or more. A later endpoint that publishes a product uses the same rule.
  static Issue? publishable(IncomingProductStatus status, int images) {
    if (status != IncomingProductStatus.published || images > 0) return null;
    return Issue(
      const PublishRequiresImage(),
      at: IssuePath.body / 'images',
      hint: const Expected('one image or more, or the status "draft"'),
    );
  }

  /// Gives the issue of the supplier [id], or `null` if the [supplier] exists and is active.
  static Issue? _supplier(String id, Supplier? supplier) => switch (supplier) {
    null => Issue(UnknownSupplier(id), at: IssuePath.body / 'supplierId'),
    Supplier(active: false) => Issue(SupplierInactive(id), at: IssuePath.body / 'supplierId'),
    _ => null,
  };
}
