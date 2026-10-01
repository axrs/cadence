/// The roots that `cadence.yaml` names for the `cadence` command.
library;

import 'events/event_bus.dart';
import 'memory_database.dart';
import 'shop_root.dart';

/// Makes the root of the tooling commands, for example `cadence check`.
///
/// The root has an empty database in memory, and a bus of the events that drops each line. The function does no
/// I/O. The tooling commands build the app with it, and do not serve requests.
ShopRoot toolingRoot() => ShopRoot(
  database: MemoryDatabase(),
  events: LogEventBus(write: _drop),
);

void _drop(String line) {}
