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
import 'shop_root.dart';

/// Makes a root on the Postgres database at [url], for example `postgresql://shop:secret@localhost:5432/shop`.
///
/// The function does not change the database. Flyway makes the tables from the files of `migrations`, and the dev
/// database gets the products and the orders of `localRoot` from `dev_data`. Run `docker compose up -d` in the folder
/// of the shop.
///
/// The function opens one connection to check the database. If the database is not available, the result is a
/// `Fail` with `Unavailable`. The refund rules read the time from [clock]. The bus of the events gives each line to
/// [log]. The function does not throw.
/// The [minimumClientVersion] is the oldest version of a client that the shop accepts, or `null` for no minimum.
Future<Checked<ShopRoot>> postgresRoot(
  String url, {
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
  switch (await pg.begin(const WorkOptions(readOnly: true), lazy: false)) {
    case Fail(:final issues):
      await pg.close();
      return Fail(issues);
    case Pass(value: final tx):
      await tx.rollback();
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

/// Drops a line of the event bus. It is the default `log`.
void _drop(String line) {}
