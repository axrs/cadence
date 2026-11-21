/// The root of the shop service.
///
/// The engine gives the root to `shopWork`, which makes the `ShopDeps` of each request. A handler never sees the
/// root.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_sql/cadence_sql.dart';
import 'package:cadence_sqlite/cadence_sqlite.dart';

import 'events/event_bus.dart';
import 'memory_database.dart';
import 'products/supplier_store.dart';
import 'refunds/shop_store.dart';
import 'shop_webhooks.dart';

/// The things that live for the whole process: the database, the bus of the events, and the suppliers.
///
/// The database is in memory, or in Postgres:
///
/// - `localRoot` makes a root with a database in memory.
/// - `postgresRoot` makes a root with a pool of Postgres connections.
/// - `sqliteRoot` makes a root with a SQLite database.
final class ShopRoot {
  /// Makes a root with the [database] in memory.
  const ShopRoot({
    required MemoryDatabase this.database,
    required this.events,
    this.suppliers = const InMemorySupplierStore.local(),
    this.shops = const InMemoryShopStore.local(),
    this.clock = const Clock.system(),
    this.minimumClientVersion,
    this.webhooks,
  }) : pool = null,
       sqlite = null;

  /// Makes a root with the [pool] of a Postgres database.
  const ShopRoot.postgres({
    required PgPool this.pool,
    required this.events,
    this.suppliers = const InMemorySupplierStore.local(),
    this.shops = const InMemoryShopStore.local(),
    this.clock = const Clock.system(),
    this.minimumClientVersion,
    this.webhooks,
  }) : database = null,
       sqlite = null;

  /// Makes a root with the SQLite database [sqlite].
  const ShopRoot.sqlite({
    required SqliteDatabase this.sqlite,
    required this.events,
    this.suppliers = const InMemorySupplierStore.local(),
    this.shops = const InMemoryShopStore.local(),
    this.clock = const Clock.system(),
    this.minimumClientVersion,
    this.webhooks,
  }) : database = null,
       pool = null;

  /// The database in memory, or `null` for a root on Postgres. Each request uses one transaction of it.
  final MemoryDatabase? database;

  /// The pool of the Postgres database, or `null` for a root in memory. Only the unit of work uses it.
  final PgPool? pool;

  /// The SQLite database, or `null` for a root in memory or on Postgres. Only the unit of work uses it.
  final SqliteDatabase? sqlite;

  /// The bus of the events.
  final EventBus events;

  /// The suppliers. They do not change, so they are not in the database.
  final SupplierStore suppliers;

  /// The shops and their plans. They do not change, so they are not in the database.
  final ShopStore shops;

  /// The clock of the refund rules. A test gives an `MkClock`.
  final Clock clock;

  /// The oldest version of a client that the shop accepts, or `null` for no minimum.
  ///
  /// The `MinimumVersionInterceptor` compares it with the header `Api-Version` of each request.
  final int? minimumClientVersion;

  /// The webhooks of the shop, or `null` for a shop that sends no webhook. A root with webhooks needs a job store.
  final ShopWebhooks? webhooks;
}
