/// The shops of the marketplace and their plans.
///
/// `CreateRefundHandler` checks that the plan of the shop includes refunds. If it does not, the response is `402`.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// A shop, with the features of its plan.
final class Shop {
  /// Makes the shop.
  const Shop(this.id, {required this.plan, this.features = const {}});

  /// The id of the shop, for example `shp_1`.
  final String id;

  /// The name of the plan, for example `basic`.
  final String plan;

  /// The features of the plan, for example `refunds_api`.
  final Set<String> features;
}

/// The shops. The service only reads them.
abstract interface class ShopStore {
  /// Gives the shop with the [id], or `null`.
  Future<Checked<Shop?>> findById(String id);
}

/// A fixed set of shops in memory. They do not change, so they are not in the database.
final class InMemoryShopStore implements ShopStore {
  /// Makes the store with the [shops].
  const InMemoryShopStore(this.shops);

  /// The shops of the local server:
  ///
  /// - `shp_1`: the plan `pro`, with the feature `refunds_api`.
  /// - `shp_2`: the plan `basic`, with no features.
  const InMemoryShopStore.local()
    : shops = const [
        Shop('shp_1', plan: 'pro', features: {'refunds_api'}),
        Shop('shp_2', plan: 'basic'),
      ];

  /// The shops.
  final List<Shop> shops;

  @override
  Future<Checked<Shop?>> findById(String id) async {
    for (final shop in shops) {
      if (shop.id == id) return Pass(shop);
    }
    return const Pass(null);
  }
}
