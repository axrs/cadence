/// The route of a note in a dart_frog project, before the move to cadence.
library;

import 'package:dart_frog/dart_frog.dart';

import '../concepts/architecture.dart' show Note, NoteStore;

// #docregion middleware
/// `routes/_middleware.dart`: gives the store to each request.
Handler beforeMiddleware(Handler handler) =>
    handler.use(provider<NoteStore>((context) => NoteStore({'nte_1': const Note('Buy milk')})));
// #enddocregion middleware

// #docregion route
/// `routes/notes/[noteId].dart`: reads the note, and writes its JSON. The file checks the method and makes each
/// error itself.
Future<Response> beforeNote(RequestContext context, String noteId) async {
  if (context.request.method != HttpMethod.get) {
    return Response(statusCode: 405);
  }
  final note = context.read<NoteStore>().notes[noteId];
  if (note == null) {
    return Response.json(statusCode: 404, body: {'error': 'not found'});
  }
  return Response.json(body: {'text': note.text});
}
// #enddocregion route
