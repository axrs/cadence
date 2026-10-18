/// The sample of the `README.md` of the repository.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';

import '../concepts/architecture.dart' show Note, readNoteId;

// #docregion app
/// `GET /notes/:noteId`: one note, or a problem with `404`.
const getNote = Endpoint<String>.get(
  '/notes/:noteId',
  name: 'GetNote',
  incoming: RequestContract(name: 'IncomingGetNote', read: readNoteId),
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

/// Builds the app. If a check fails, the `Fail` gives each issue, and nothing starts.
Checked<App<Map<String, Note>, Map<String, Note>>> buildApp(Map<String, Note> notes) => App.build(
  routes: const [Route.of(getNote, GetNoteHandler.new)],
  root: notes,
  work: const UnitOfWork.none(reason: 'the notes are in memory'),
);

/// Serves the app on `localhost:8080`.
Future<void> main() => serveShelf(() async => buildApp({'nte_1': const Note('Buy milk')}));
// #enddocregion app
