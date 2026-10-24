/// An example of `cadence_shelf`: serve a cadence app on a local server.
///
/// Run it with `dart run example/example.dart`, then open `http://localhost:8080/notes/nte_1`. Stop it with Ctrl+C:
/// the server finishes the open requests first.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:shelf/shelf.dart' as shelf;

/// A note.
final class Note {
  /// Makes the note with the [text].
  const Note(this.text);

  /// The text of the note.
  final String text;

  /// The contract of a note in a response.
  static const contract = Contract<Note>(name: 'Note', schema: ObjectRule(_read), toData: _toData);

  static Checked<Note> _read(ObjectReader f) {
    final text = f.required('text', const TextRule(minLength: 1));
    return f.build(() => Note(text()));
  }

  static Object? _toData(Note note) => {'text': note.text};
}

Checked<String> _readNoteId(RequestReader r) {
  final id = r.path('noteId', const TextRule(maxLength: 40));
  return r.build(() => id());
}

/// `GET /notes/:noteId`: one note, or a problem with `404`.
const getNote = Endpoint<String>.get(
  '/notes/:noteId',
  name: 'GetNote',
  incoming: RequestContract(name: 'IncomingGetNote', read: _readNoteId),
  authentication: Authentication.none,
  responses: {200: ResponseSpec.of(Note.contract)},
  issues: {NotFound.info},
);

/// Gives the note of the id.
final class GetNoteHandler extends ActionHandler<String> {
  /// Makes the handler with the [notes], by id.
  const GetNoteHandler(this.notes);

  /// The notes, by id.
  final Map<String, Note> notes;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (notes[incoming]) {
    final note? => Reply.ok(Note.contract.of(note)),
    null => Reply.fail(NotFound('note', incoming)),
  };
}

/// Builds the app. `App.build` does no I/O.
Checked<App<Map<String, Note>, Map<String, Note>>> buildApp() => App.build(
  routes: const [Route.of(getNote, GetNoteHandler.new)],
  root: {'nte_1': const Note('Buy milk')},
  work: const UnitOfWork.none(reason: 'the notes are in memory'),
);

/// Gives the app as a shelf handler. Use it to mount the app in a shelf pipeline that you have.
shelf.Handler handlerOf(App<Map<String, Note>, Map<String, Note>> app) => toShelf(app);

/// Serves the app on `localhost:8080`. If `App.build` fails, `serveShelf` writes each issue and does not start.
Future<void> main() => serveShelf(() async => buildApp());
