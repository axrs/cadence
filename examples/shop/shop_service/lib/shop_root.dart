/// The root of the shop service.
library;

import 'package:cadence_sql/cadence_sql.dart';

import 'events/event_bus.dart';
import 'memory_database.dart';
import 'products/supplier_store.dart';

/// The things that live for the whole process: the database, the bus of the events, and the suppliers.
///
/// The database is in memory, or in Postgres:
///
/// - `localRoot` makes a root with a database in memory.
/// - `postgresRoot` makes a root with a pool of Postgres connections.
final class ShopRoot {
  /// Makes a root with the [database] in memory.
  const ShopRoot({
    required MemoryDatabase this.database,
    required this.events,
    this.suppliers = const MemorySupplierStore.local(),
  }) : pool = null;

  /// Makes a root with the [pool] of a Postgres database.
  const ShopRoot.postgres({
    required PgPool this.pool,
    required this.events,
    this.suppliers = const MemorySupplierStore.local(),
  }) : database = null;

  /// The database in memory, or `null` for a root on Postgres. Each request uses one transaction of it.
  final MemoryDatabase? database;

  /// The pool of the Postgres database, or `null` for a root in memory. Only the unit of work uses it.
  final PgPool? pool;

  /// The bus of the events.
  final EventBus events;

  /// The suppliers. They do not change, so they are not in the database.
  final SupplierStore suppliers;
}
