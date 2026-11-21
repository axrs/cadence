/// Serves the recipe on a local machine.
///
/// Run `dart run bin/server.dart`. The server listens on `localhost:8080`. Set `PORT` to use a different port.
///
/// Set `CURSOR_KEY` to the secret key of the cursors, with 32 bytes or more. If it is not there, the app does not
/// build, and the server does not start.
library;

import 'dart:io';

import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:cookbook_list_with_cursors/app.dart';

Future<void> main() => serveShelf(
  () async => buildTasksApp(
    TasksDeps(tasks: InMemoryTaskStore(sampleTasks()), cursorKeys: [?Platform.environment['CURSOR_KEY']]),
  ),
  port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
);
