import 'package:shop_service/shop_service.dart';

import 'support/create_product_suite.dart';

/// The shop on a database in memory.
final class MemoryShopUnderTest implements ShopUnderTest {
  MemoryShopUnderTest(this.root);

  @override
  final ShopRoot root;

  @override
  Future<List<(String, String)>> outbox() async => [
    for (final entry in root.database!.outbox.entries) (entry.type, entry.status),
  ];

  @override
  Future<int> productsWithSku(String sku) async =>
      (await root.database!.products.findIdBySku(Sku(sku))).valueOrNull == null ? 0 : 1;
}

void main() {
  runCreateProductSuite('a database in memory', () async => MemoryShopUnderTest((await localRoot()).valueOrNull!));
}
