/// Serves the recipe on a local machine, with the job workers in the same process.
///
/// Run `dart run bin/server.dart`. The server listens on `localhost:8080`. Set `PORT` to use a different port.
library;

import 'dart:io';

import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:cookbook_saga/app.dart';

Future<void> main() => serveShelf(
  () async => buildOrdersApp(toolingRoot()),
  port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
  jobs: true,
);
