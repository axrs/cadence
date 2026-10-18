/// The root of the shop service for a local machine.
///
/// `bin/server.dart` and `cadence dev` use this root when `DATABASE_URL` has no value. The walkthrough of the README
/// uses the seed data of this file.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'events/event_bus.dart';
import 'memory_database.dart';
import 'products/product.dart';
import 'refunds/order.dart';
import 'shop_root.dart';

/// Makes a root with a database in memory, and fills it with [seedProducts].
///
/// Each commit of the database waits for [commitDelay]. The default is no delay. The bus of the events is a
/// `LogEventBus` that gives each line to [log]. The default [log] drops the lines. The function does no I/O. The
/// result is a `Future` and a `Checked`, the same as a root that opens a database. The [minimumClientVersion] is
/// the oldest version of a client that the shop accepts, or `null` for no minimum.
Future<Checked<ShopRoot>> localRoot({
  Duration commitDelay = Duration.zero,
  void Function(String line) log = _drop,
  int? minimumClientVersion,
}) async => Pass(
  ShopRoot(
    database: MemoryDatabase(products: seedProducts, orders: seedOrders, commitDelay: commitDelay),
    events: LogEventBus(write: log),
    minimumClientVersion: minimumClientVersion,
  ),
);

/// Drops a line of the event bus. It is the default `log`.
void _drop(String line) {}

/// The orders of a local root, each paid on 2026-12-01 in AUD:
///
/// - `ord_1` of the shop `shp_1`: three mugs of 50.00 (`lin_1`) and a lamp of 20.00 (`lin_2`).
/// - `ord_2` of `shp_1`: placed by `usr_customer`, so this staff member cannot refund it.
/// - `ord_3` of the shop `shp_2`, whose plan has no refunds.
final seedOrders = [
  _order('ord_1', 'shp_1', 'usr_buyer'),
  _order('ord_2', 'shp_1', 'usr_customer'),
  _order('ord_3', 'shp_2', 'usr_buyer'),
];

/// Makes an order of the seed: two lines, paid on 2026-12-01 in AUD, and delivered.
Order _order(String id, String shopId, String placedBy) => Order(
  id: id,
  shopId: shopId,
  placedBy: placedBy,
  status: OrderStatus.delivered,
  paidAt: DateTime.utc(2026, 12, 1),
  currency: 'AUD',
  version: 1,
  lines: const [
    OrderLine(id: 'lin_1', quantity: 3, unitPrice: Money.minor(5000, 'AUD')),
    OrderLine(id: 'lin_2', quantity: 1, unitPrice: Money.minor(2000, 'AUD')),
  ],
);

/// The products of a local root:
///
/// - `prd_1`: a published lamp.
/// - `prd_2`: a published chair with no description.
/// - `prd_draft`: a draft. A client gets `404`.
/// - `prd_old`: a discontinued product. A client gets `410`.
final seedProducts = [
  _product('prd_1', 'LAMP-01', 'Desk lamp', 'A small lamp for a desk.', 1995, ProductStatus.published),
  _product('prd_2', 'CHAIR-01', 'Oak chair', null, 12900, ProductStatus.published),
  _product('prd_draft', 'SOFA-01', 'Sofa', null, 89900, ProductStatus.draft),
  _product('prd_old', 'STOOL-01', 'Stool', null, 4500, ProductStatus.discontinued),
];

/// Makes a product of the seed, from the supplier of the local root, with no images.
///
/// The [price] is in cents of EUR. The cost price is half of the price.
Product _product(String id, String sku, String name, String? description, int price, ProductStatus status) => Product(
  id: ProductId(id),
  sku: Sku(sku),
  name: name,
  description: description,
  price: Money.minor(price, 'EUR'),
  costPrice: Money.minor(price ~/ 2, 'EUR'),
  supplierId: const SupplierId('4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c'),
  status: status,
  images: const [],
  version: 1,
  createdAt: DateTime.utc(2026, 12, 1),
  updatedAt: DateTime.utc(2026, 12, 1),
);
