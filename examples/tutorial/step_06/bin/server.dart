/// Serves the shop service on a local machine.
///
/// Run `dart run bin/server.dart`. The server listens on `localhost:8080`. Set the environment variable `PORT` to
/// use a different port. Press Ctrl+C to stop the server.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:tutorial_step_06/service/app.dart';
import 'package:tutorial_step_06/service/staff.dart';

Future<void> main() => serveShelf(
  () async => switch (await devRoot()) {
    Fail(:final issues) => Fail(issues),
    Pass(:final value) => buildShopApp(value, auth: const StaffAuthenticator()),
  },
  port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
);
