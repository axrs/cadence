/// Tests the pure rules of a new product, `ProductDraftRules`, with no app.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

/// The id of the supplier of each request.
const supplierId = '4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c';

/// An active supplier with the id [supplierId].
const supplier = Supplier(SupplierId(supplierId));

/// A request of a desk with the [status] and the [images].
IncomingCreateProduct request({
  IncomingProductStatus status = IncomingProductStatus.draft,
  List<IncomingImage> images = const [],
}) => IncomingCreateProduct(
  sku: 'DESK-01',
  name: 'Standing desk',
  price: const IncomingMoney(amount: '349.00', currency: 'EUR'),
  supplierId: supplierId,
  status: status,
  images: images,
);

/// An image of the desk.
const image = IncomingImage(url: 'https://cdn.example/desk.jpg', alt: 'The desk');

/// The code and the pointer of each issue of [checked].
List<(String, String?)> issuesOf(Checked<Object?> checked) => [
  for (final issue in checked.issuesOrNull ?? const <Issue>[]) (issue.code, issue.pointer),
];

void main() {
  test('a valid draft gives the fields of the new product', () {
    final product = ProductDraftRules.check(request(), supplier: supplier, skuOwner: null).valueOrNull!;
    expect((product.sku, product.status, product.supplierId), (const Sku('DESK-01'), ProductStatus.draft, supplier.id));
    expect(product.price, const Money.minor(34900, 'EUR'));
    expect(product.images, isEmpty);
  });

  test('a published product with an image keeps the image', () {
    final product = ProductDraftRules.check(
      request(status: IncomingProductStatus.published, images: [image]),
      supplier: supplier,
      skuOwner: null,
    ).valueOrNull!;
    expect(product.status, ProductStatus.published);
    expect([for (final image in product.images) (image.url, image.alt)], [(image.url, image.alt)]);
  });

  test('a supplier that does not exist is UnknownSupplier, and an inactive supplier is SupplierInactive', () {
    expect(issuesOf(ProductDraftRules.check(request(), supplier: null, skuOwner: null)), [
      ('shop.unknown_supplier', '/body/supplierId'),
    ]);
    final inactive = ProductDraftRules.check(
      request(),
      supplier: const Supplier(SupplierId(supplierId), active: false),
      skuOwner: null,
    );
    expect(issuesOf(inactive), [('shop.supplier_inactive', '/body/supplierId')]);
    expect(inactive.issuesOrNull!.status, 409);
  });

  test('a SKU that an other product has is SkuTaken at /body/sku', () {
    final taken = ProductDraftRules.check(request(), supplier: supplier, skuOwner: const ProductId('prd_9'));
    expect(issuesOf(taken), [('shop.sku_taken', '/body/sku')]);
    expect(taken.issuesOrNull!.status, 409);
  });

  test('a published product with no image is PublishRequiresImage at /body/images', () {
    final checked = ProductDraftRules.check(
      request(status: IncomingProductStatus.published),
      supplier: supplier,
      skuOwner: null,
    );
    expect(issuesOf(checked), [('shop.publish_requires_image', '/body/images')]);
    expect(ProductDraftRules.publishable(IncomingProductStatus.draft, 0), isNull);
  });

  test('all the issues come back together, and a 400 comes before a 409', () {
    final checked = ProductDraftRules.check(
      request(status: IncomingProductStatus.published),
      supplier: const Supplier(SupplierId(supplierId), active: false),
      skuOwner: const ProductId('prd_9'),
    );
    expect(issuesOf(checked), [
      ('shop.supplier_inactive', '/body/supplierId'),
      ('shop.sku_taken', '/body/sku'),
      ('shop.publish_requires_image', '/body/images'),
    ]);
    expect(checked.issuesOrNull!.status, 400);
  });
}
