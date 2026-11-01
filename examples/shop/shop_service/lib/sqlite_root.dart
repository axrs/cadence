/// The root of the shop service on a SQLite database.
///
/// `cadence dev` uses this root when `DATABASE_PATH` has a value. The handlers are the same as in memory. Only the
/// stores and the unit of work change.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sqlite/cadence_sqlite.dart';

import 'events/event_bus.dart';
import 'shop_root.dart';

/// Makes a root on the SQLite file at [path], for example `data/shop.db`.
///
/// The function does not change the tables. Flyway makes them from the files of `sqlite/migrations`, and the dev
/// database gets the products and the orders of `localRoot` from `sqlite/dev_data`.
///
/// If SQLite cannot open the file, the result is a `Fail`. The refund rules read the time from [clock]. The bus of
/// the events gives each line to [log]. The [minimumClientVersion] is the oldest version of a client that the shop
/// accepts, or `null` for no minimum. The function does not throw.
Future<Checked<ShopRoot>> sqliteRoot(
  String path, {
  Clock clock = const Clock.system(),
  required void Function(String line) log,
  int? minimumClientVersion,
}) async => (await SqliteDatabase.open(path)).map(
  (database) => ShopRoot.sqlite(
    sqlite: database,
    events: LogEventBus(write: log),
    clock: clock,
    minimumClientVersion: minimumClientVersion,
  ),
);
