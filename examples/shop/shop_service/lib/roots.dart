/// The roots that `cadence.yaml` names for the `cadence` command.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'events/event_bus.dart';
import 'local_root.dart';
import 'memory_database.dart';
import 'shop_deps.dart';
import 'shop_root.dart';
import 'staff.dart';

/// Makes the root of the tooling commands, for example `cadence check`.
///
/// The root has an empty database in memory, and a bus of the events that drops each line. The function does no
/// I/O. The tooling commands build the app with it, and do not serve requests.
ShopRoot toolingRoot() => ShopRoot(
  database: MemoryDatabase(),
  events: LogEventBus(write: _drop),
);

/// Makes the root of `cadence dev`: a `localRoot` that writes each published event to the standard output.
Future<Checked<ShopRoot>> devRoot() => localRoot(log: stdout.writeln);

/// Gives the authenticator of `cadence dev`: the local staff, with one token for each catalog role.
///
/// For example, send `Authorization: Bearer local-publisher`. The function does not use the [root].
Authenticator<ShopDeps> devAuthenticator(ShopRoot root) => StaffAuthenticator.local();

void _drop(String line) {}
