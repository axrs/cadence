/// Serves the recipe on a local machine.
///
/// Run `dart run bin/server.dart`. The server listens on `localhost:8080`. Set `PORT` to use a different port. Send
/// `Authorization: Bearer local-ana` to be the user `ana` of the tenant `acme`.
library;

import 'dart:io';

import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:cookbook_tenant_rate_limits/app.dart';

Future<void> main() => serveShelf(
  () async => buildReportsApp(toolingRoot()),
  port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
);
