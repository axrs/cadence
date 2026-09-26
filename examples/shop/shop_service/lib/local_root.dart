/// The root of the shop service for a local machine.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'events/event_bus.dart';
import 'memory_database.dart';
import 'products/product.dart';
import 'shop_root.dart';

/// Makes a root with a database in memory, and fills it with [seedProducts].
///
/// Each commit of the database waits for [commitDelay]. The default is no delay. The bus of the events is a
/// `LogEventBus` that gives each line to [log]. The default [log] drops the lines. The function does no I/O. The
/// result is a `Future` and a `Checked`, the same as a root that opens a database.
Future<Checked<ShopRoot>> localRoot({
  Duration commitDelay = Duration.zero,
  void Function(String line) log = _drop,
}) async => Pass(
  ShopRoot(
    database: MemoryDatabase(products: seedProducts, commitDelay: commitDelay),
    events: LogEventBus(write: log),
  ),
);

void _drop(String line) {}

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
