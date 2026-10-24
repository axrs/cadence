/// An example of `cadence`: an app with one route, called in memory with no server.
///
/// Run it with `dart run example/example.dart`. An adapter, for example `cadence_shelf`, calls the app in the same
/// way for each request of a server.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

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

/// Gives the note of the id. The handler returns a reply and does not throw.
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

/// Builds the app. `App.build` does no I/O. If a check fails, the `Fail` gives each issue.
Checked<App<Map<String, Note>, Map<String, Note>>> buildApp(Map<String, Note> notes) => App.build(
  routes: const [Route.of(getNote, GetNoteHandler.new)],
  root: notes,
  work: const UnitOfWork.none(reason: 'the notes are in memory'),
);

/// Sends `GET [path]` to the [app], and gives the status and the body as text.
Future<String> get(App<Map<String, Note>, Map<String, Note>> app, String path) async {
  final response = await app.call(
    RawRequest(
      method: HttpMethod.get,
      uri: Uri.parse(path),
      headers: Headers.of({'accept': 'application/json'}),
      body: RequestBody.empty(),
      meta: const RequestMeta(requestId: 'req_1', source: 'example'),
    ),
  );
  return '${response.status} ${utf8.decode(response.body.bytes ?? const [])}';
}

Future<void> main() async {
  final app = switch (buildApp({'nte_1': const Note('Buy milk')})) {
    Pass(:final value) => value,
    Fail(:final issues) => throw StateError('$issues'),
  };
  print(await get(app, '/notes/nte_1'));
  print(await get(app, '/notes/nte_2'));
}
