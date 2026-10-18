/// The change of a product into its public form.
///
/// Each handler of the products calls these functions. The internal model never goes into a response directly.
library;

import 'package:shop_contracts/shop_contracts.dart';

import 'product.dart';

/// Gives the public form of [product]. This is the only place where a `Product` becomes public.
///
/// The function copies each public field one at a time. It does not copy `costPrice`, `supplierId`, `status`,
/// `version` and `createdAt`, because they are internal. The images are only in the result if [include] has
/// `ProductInclude.images`.
OutgoingProduct toOutgoingProduct(Product product, {required Set<ProductInclude> include}) => OutgoingProduct(
  id: product.id.value,
  sku: product.sku.value,
  name: product.name,
  description: product.description,
  price: OutgoingMoney(amount: product.price.toDecimalString(), currency: product.price.currency),
  images: include.contains(ProductInclude.images) ? [for (final image in product.images) toOutgoingImage(image)] : null,
  updatedAt: product.updatedAt,
);

/// Gives the `ETag` of [product]: its id and its version, for example `"prd_1.3"`.
String etagOf(Product product) => '"${product.id.value}.${product.version}"';

/// Gives the public form of [image].
OutgoingImage toOutgoingImage(ProductImage image) => OutgoingImage(url: image.url, alt: image.alt);
