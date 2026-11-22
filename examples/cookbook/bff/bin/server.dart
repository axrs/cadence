/// Serves the recipe on a local machine.
///
/// Run `dart run bin/fake_notes_api.dart` first, then `dart run bin/server.dart`. Open `http://localhost:8080`.
/// Set `PORT` to use a different port, and `NOTES_API_URL` to use a different notes API.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:cookbook_bff/app.dart';
import 'package:cookbook_bff/http_notes_api.dart';
import 'package:cookbook_bff/notes_api.dart';

// #docregion server
Future<void> main() {
  final notesApi = Uri.parse(Platform.environment['NOTES_API_URL'] ?? 'http://localhost:8081');
  // The sessions are in memory, so a restart signs each browser out. Use a store of a database in production.
  final root = BffRoot(
    sessions: Sessions(store: InMemorySessionStore()),
    notes: Notes(HttpNotesApi(notesApi)),
    frontEnd: DirectorySource('public'),
  );
  return serveShelf(
    () async => buildBff(root, security: const SecurityPolicy.strict(environment: .local)),
    port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
  );
}
// #enddocregion server
