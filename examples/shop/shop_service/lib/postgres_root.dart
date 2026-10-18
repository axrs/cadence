/// The root of the shop service on a Postgres database.
///
/// `bin/server.dart` and `cadence dev` use this root when `DATABASE_URL` has a value. The handlers are the same as
/// in memory. Only the stores and the unit of work change.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:cadence_sql/cadence_sql.dart';
import 'package:postgres/postgres.dart';

import 'events/event_bus.dart';
import 'local_root.dart';
import 'products/pg_product_store.dart';
import 'products/product.dart';
import 'refunds/order.dart';
import 'refunds/order_store.dart';
import 'refunds/pg_order_store.dart';
import 'shop_root.dart';

/// The statements that make the tables of the shop: the products, the orders and their refunds, the idempotency
/// keys and the outbox.
///
/// Each statement does nothing if its table is there. Thus [migrateShop] can run at each start.
const shopSchema = [
  ...PgProductStore.schema,
  ...PgOrderStore.schema,
  ...PgIdempotencyStore.schema,
  ...PgOutboxStore.schema,
];

/// Makes a root on the Postgres database at [url], for example `postgresql://shop:secret@localhost:5432/shop`.
///
/// The function makes the tables, and adds the [seed] products and the [orders] that are not there. The defaults are
/// the products and the orders of `localRoot`. The refund rules
/// read the time from [clock]. The bus of the events gives each line to [log]. If the database is not available, the
/// result is a `Fail` with `Unavailable`. The function does not throw.
/// The [minimumClientVersion] is the oldest version of a client that the shop accepts, or `null` for no minimum.
Future<Checked<ShopRoot>> postgresRoot(
  String url, {
  Iterable<Product>? seed,
  Iterable<Order>? orders,
  Clock clock = const Clock.system(),
  void Function(String line) log = _drop,
  int? minimumClientVersion,
}) async {
  final Pool<Object?> pool;
  try {
    pool = Pool<Object?>.withUrl(url);
  } on Object catch (error, stackTrace) {
    return Fail(Issues.single(Unexpected(error, stackTrace)));
  }
  final pg = PgPool(pool);
  final migrated = await migrateShop(pg, seed: seed ?? seedProducts, orders: orders ?? seedOrders);
  if (migrated case Fail(:final issues)) {
    await pg.close();
    return Fail(issues);
  }
  return Pass(
    ShopRoot.postgres(
      pool: pg,
      events: LogEventBus(write: log),
      clock: clock,
      minimumClientVersion: minimumClientVersion,
    ),
  );
}

/// Makes the tables of [shopSchema] in one transaction, and adds the [seed] products and the [orders] that are not
/// there.
///
/// After the seed, the sequence of the ids continues after the largest id `prd_<n>`.
Future<Checked<void>> migrateShop(
  PgPool pool, {
  Iterable<Product> seed = const [],
  Iterable<Order> orders = const [],
}) async {
  final Checked<PgTx> begun = await pool.begin(const WorkOptions(), lazy: false);
  switch (begun) {
    case Fail(:final issues):
      return Fail(issues);
    case Pass(value: final tx):
      final statements = <(Object, Map<String, Object?>?)>[
        for (final statement in shopSchema) (statement, null),
        for (final product in seed) (PgProductStore.insert, PgProductStore.parametersOf(product)),
        (PgProductStore.syncIds, null),
        for (final order in orders) (PgOrderStore.insert, orderRow(order)),
      ];
      for (final (statement, parameters) in statements) {
        if (await tx.execute(statement, parameters: parameters) case Fail(:final issues)) {
          await tx.rollback();
          return Fail(issues);
        }
      }
      return tx.commit();
  }
}

/// Drops a line of the event bus. It is the default `log`.
void _drop(String line) {}
