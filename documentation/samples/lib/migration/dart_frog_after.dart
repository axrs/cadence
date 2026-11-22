/// The route of a note in a dart_frog project, after the move to cadence.
library;

import 'package:cadence/cadence.dart' show Route;
import 'package:cadence_dart_frog/cadence_dart_frog.dart';
import 'package:dart_frog/dart_frog.dart';

import '../concepts/architecture.dart';

// #docregion middleware
/// `routes/_middleware.dart`: builds the cadence app one time, and gives it to each request. If the app does not
/// build, each request gets `503`.
Handler afterMiddleware(Handler handler) =>
    handler.use(cadenceProvider(() => buildNotesApp((notes: NoteStore({'nte_1': const Note('Buy milk')})))));
// #enddocregion middleware

// #docregion route
/// The cadence route of the endpoint `getNote`. The handler is the one of the app.
final noteRoute = Route<String, NotesDeps>.of(getNote, (deps) => GetNoteHandler(deps.notes));

/// `routes/notes/[noteId].dart`: dart_frog finds the file, and cadence serves the method. The contract reads the
/// id, the engine gives `405` with `Allow` for other methods, and each error is a problem.
Future<Response> afterNote(RequestContext context, String noteId) => cadenceFrog(
  context,
  routes: {
    .get: [noteRoute],
  },
  pathParameters: {'noteId': noteId},
);
// #enddocregion route

// #docregion catch-all
/// `routes/[...path].dart`: gives each other request to the app. Use it to move the routes one at a time. You can
/// also use it to give each request to cadence (mode B). dart_frog gives the path as the second argument. The app reads
/// the path from the request.
Future<Response> afterOther(RequestContext context, String _) => cadenceApp(context);
// #enddocregion catch-all
