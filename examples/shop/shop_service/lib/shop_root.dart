/// The root of the shop service.
library;

import 'events/event_bus.dart';
import 'memory_database.dart';
import 'products/supplier_store.dart';

/// The things that live for the whole process: the database, the bus of the events, and later the pools.
///
/// `localRoot` makes a root with a database in memory. A runtime with a database server makes its own root.
final class ShopRoot {
  /// Makes the root.
  const ShopRoot({required this.database, required this.events, this.suppliers = const MemorySupplierStore.local()});

  /// The database. Each request uses one transaction of it.
  final MemoryDatabase database;

  /// The bus of the events.
  final EventBus events;

  /// The suppliers. They do not change, so they are not in the [database].
  final SupplierStore suppliers;
}
