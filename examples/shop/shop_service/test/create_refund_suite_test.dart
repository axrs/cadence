/// Runs the CreateRefund suite of `support/create_refund_suite.dart` on the database in memory, with the seed orders.
///
/// `postgres_test.dart` runs the same suite on Postgres.
library;

import 'package:cadence_test/cadence_test.dart';
import 'package:shop_service/shop_service.dart';

import 'support/create_refund_suite.dart';

/// The shop on a database in memory, with the seed orders.
final class MemoryRefundShopUnderTest implements RefundShopUnderTest {
  /// Makes the shop with the seed orders, and a clock at [start].
  MemoryRefundShopUnderTest() : clock = MkClock(start) {
    root = ShopRoot(
      database: MemoryDatabase(products: seedProducts, orders: seedOrders),
      events: LogEventBus(write: (_) {}),
      clock: clock,
    );
  }

  @override
  late final ShopRoot root;

  @override
  final MkClock clock;

  @override
  Future<List<(String, String)>> outbox() async => [
    for (final entry in root.database!.outbox.entries) (entry.type, entry.status),
  ];

  @override
  Future<int> productsWithSku(String sku) async =>
      (await root.database!.products.findIdBySku(Sku(sku))).valueOrNull == null ? 0 : 1;

  @override
  Future<int> orderVersion(String orderId) async =>
      (await root.database!.orders.findInShop('shp_1', orderId)).valueOrNull!.version;

  @override
  Future<int> refundCount() async => root.database!.orders.refundRows.length;
}

void main() {
  runCreateRefundSuite('a database in memory', () async => MemoryRefundShopUnderTest());
}
