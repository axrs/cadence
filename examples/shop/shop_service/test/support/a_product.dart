/// Test data of the products.
library;

import 'package:shop_service/shop_service.dart';

/// A published product, with the fields that a test does not name.
Product aProduct({
  String id = 'prd_1',
  ProductStatus status = .published,
  List<ProductImage> images = const [],
  int version = 3,
}) => Product(
  id: ProductId(id),
  sku: const Sku('LAMP-01'),
  name: 'Desk lamp',
  description: null,
  price: const Money.minor(1995, 'EUR'),
  costPrice: const Money.minor(500, 'EUR'),
  supplierId: const SupplierId('4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c'),
  status: status,
  images: images,
  version: version,
  createdAt: DateTime.utc(2026, 11, 1),
  updatedAt: DateTime.utc(2026, 12, 6, 9, 30),
);

/// Product [n]. The names repeat each 3 products and the times repeat each 4 products, so the tie-breaker must
/// order them. Product 0 is a draft, so the list does not show it.
Product aListedProduct(int n, {String currency = 'EUR'}) {
  final base = aProduct(id: 'prd_$n', status: n == 0 ? .draft : .published);
  return Product(
    id: base.id,
    sku: Sku('SKU-$n'),
    name: ['Desk lamp', 'Chair', 'Table'][n % 3],
    description: null,
    price: Money.minor(1000 + n, currency),
    costPrice: base.costPrice,
    supplierId: base.supplierId,
    status: base.status,
    images: const [],
    version: 1,
    createdAt: base.createdAt,
    updatedAt: base.updatedAt.add(Duration(minutes: n % 4)),
  );
}

/// The [product] with another [sku]. The other fields stay the same.
Product withSku(Product product, Sku sku) => Product(
  id: product.id,
  sku: sku,
  name: product.name,
  description: product.description,
  price: product.price,
  costPrice: product.costPrice,
  supplierId: product.supplierId,
  status: product.status,
  images: product.images,
  version: product.version,
  createdAt: product.createdAt,
  updatedAt: product.updatedAt,
);
