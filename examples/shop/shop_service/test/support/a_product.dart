/// Test data of the products.
library;

import 'package:shop_service/shop_service.dart';

/// A published product, with the fields that a test does not name.
Product aProduct({
  String id = 'prd_1',
  ProductStatus status = ProductStatus.published,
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
