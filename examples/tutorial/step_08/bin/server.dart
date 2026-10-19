/// Serves the shop service on a local machine.
///
/// Run `dart run bin/server.dart`. The server reads these environment variables:
///
/// - `CURSOR_KEY`: the secret key of the cursors, with 32 bytes or more. It is necessary.
/// - `DATABASE_URL`: the Postgres database. If it is not there, the store is in memory.
/// - `HOST`: the address to listen on. The default is `localhost`. A container uses `0.0.0.0`.
/// - `PORT`: the port to listen on. The default is 8080.
///
/// Press Ctrl+C to stop the server.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:tutorial_step_08/service/app.dart';
import 'package:tutorial_step_08/service/staff.dart';

Future<void> main() => serveShelf(
  () async => switch (await serverRoot()) {
    Fail(:final issues) => Fail(issues),
    Pass(:final value) => buildShopApp(value, auth: const StaffAuthenticator()),
  },
  host: Platform.environment['HOST'] ?? 'localhost',
  port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
);
