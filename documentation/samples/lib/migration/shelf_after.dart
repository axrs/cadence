/// The same service during and after the move to cadence, for the migration guide from shelf.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:shelf/shelf.dart' as shelf;

import '../concepts/architecture.dart';

// #docregion during
/// The paths that cadence serves now. Add a path when you move its route.
const movedPaths = ['notes/'];

/// Sends each request of a moved path to the cadence app, and each other request to the old handler.
///
/// The app gives each response of a moved path, also a `404` for a note that does not exist.
shelf.Handler duringMove(App<NotesDeps, NotesDeps> app, shelf.Handler old) {
  final cadence = toShelf(app);
  return (request) => movedPaths.any(request.url.path.startsWith) ? cadence(request) : old(request);
}
// #enddocregion during

// #docregion after
/// Serves the service with cadence only, after the move of each route.
///
/// `serveShelf` builds the app, stops on `SIGINT` or `SIGTERM`, and waits for the work after each response.
Future<void> serveAfter(NoteStore store, int port) => serveShelf<NotesDeps, NotesDeps>(
  () async => buildNotesApp((notes: store)),
  port: port,
);
// #enddocregion after
