/// The samples of the page about the architecture.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

// #docregion contracts
/// A note, as clients see it. This code goes in the contracts package, which imports only `cadence_contract`.
final class Note {
  /// Makes a note.
  const Note(this.text);

  /// The text of the note.
  final String text;

  /// The contract of a note.
  static const contract = Contract<Note>(name: 'Note', schema: ObjectRule(_read), toData: _toData);

  static Checked<Note> _read(ObjectReader f) {
    final text = f.required('text', const TextRule());
    return f.build(() => Note(text()));
  }

  static Object? _toData(Note note) => {'text': note.text};
}

/// Reads the id of the note from the path.
Checked<String> readNoteId(RequestReader r) {
  final id = r.path('noteId', const TextRule());
  return r.build(() => id());
}

/// `GET /notes/:noteId`.
const getNote = Endpoint<String>(
  name: 'GetNote',
  method: HttpMethod.get,
  path: '/notes/:noteId',
  incoming: RequestContract<String>(name: 'IncomingGetNote', read: readNoteId),
  authentication: Authentication.none,
  responses: {200: ResponseSpec.of(Note.contract)},
  issues: {NotFound.info},
);
// #enddocregion contracts

// #docregion dependencies
/// The store of the notes. A real app uses a database.
final class NoteStore {
  /// Makes a store with the [notes], by id.
  NoteStore(this.notes);

  /// The notes, by id.
  final Map<String, Note> notes;
}

/// The dependencies of each request: a record of the app. cadence does not look inside it.
typedef NotesDeps = ({NoteStore notes});

/// Gives the note of the id, or `404`. The handler gets its store through the constructor.
final class GetNoteHandler extends ActionHandler<String> {
  /// Makes the handler.
  const GetNoteHandler(this.notes);

  /// The store of the notes.
  final NoteStore notes;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (notes.notes[incoming]) {
    final note? => Reply.ok(Note.contract.of(note)),
    null => Reply.fail(NotFound('note', incoming)),
  };
}
// #enddocregion dependencies

// #docregion build
/// Builds the app from the [root]. `App.build` does no I/O. If a check fails, the `Fail` lists each issue.
Checked<App<NotesDeps, NotesDeps>> buildNotesApp(NotesDeps root) => App.build<NotesDeps, NotesDeps>(
  routes: [Route.of(getNote, (deps) => GetNoteHandler(deps.notes))],
  root: root,
  work: const UnitOfWork.none(reason: 'the notes are in memory'),
);
// #enddocregion build

// #docregion call
/// Sends `GET /notes/[id]` to the [app], with no server. Each adapter makes a `RawRequest` in the same way.
Future<RawResponse> getNoteOf(App<NotesDeps, NotesDeps> app, String id) => app.call(
  RawRequest(
    method: HttpMethod.get,
    uri: Uri.parse('/notes/$id'),
    headers: Headers.of({'accept': 'application/json'}),
    body: RequestBody.empty(),
    meta: const RequestMeta(requestId: 'req_1', source: 'test'),
  ),
);
// #enddocregion call
