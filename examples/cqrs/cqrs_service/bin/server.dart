/// Serves the to-do service on a local machine.
///
/// Run `dart run bin/server.dart` in `examples/cqrs/cqrs_service`. The server listens on `localhost:8080`. Set the
/// environment variable `PORT` to use a different port. Press Ctrl+C to stop the server.
///
/// The server writes each command and each event to the log in the format `text`. The server also runs the outbox
/// relay. It delivers each event that the engine did not deliver after the response.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:cqrs_service/cqrs_service.dart';

/// Builds the app on a new, empty database, and serves it until the process stops.
Future<void> main() => serveShelf<TodoDatabase, TodoDeps>(
  () async => buildTodoApp(
    TodoDatabase(),
    observability: Observability(
      logs: LogPolicy(outputs: [LogOutputs.stdout(format: LogFormat.text)]),
    ),
  ),
  port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
  // After a batch with no entries, the relay waits for 5 seconds.
  relay: const RelayOptions(idle: Duration(seconds: 5)),
);
