/// An example of `cadence_test`: test an app in memory with `MkApp`, `MkRequest` and the matchers.
///
/// Run it with `dart test example/example.dart`. [example/fake_pattern.dart](fake_pattern.dart) shows how to write
/// a fake for an interface.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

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
    return f.build(() => Note(text.value));
  }

  static Object? _toData(Note note) => {'text': note.text};
}

Checked<String> _readNoteId(RequestReader r) {
  final id = r.path('noteId', const TextRule(maxLength: 40));
  return r.build(() => id.value);
}

/// `GET /notes/:noteId`: one note, or a problem with `404`.
const getNote = Endpoint.get(
  '/notes/:noteId',
  name: 'GetNote',
  incoming: RequestContract(name: 'IncomingGetNote', read: _readNoteId),
  authentication: .none,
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

void main() {
  // `UnitOfWork.none` needs the type of the dependencies, so the type argument stays.
  // ignore: avoid-inferrable-type-arguments
  final app = MkApp<Map<String, Note>>(
    routes: const [Route.of(getNote, GetNoteHandler.new)],
    dependencies: {'nte_1': const Note('Buy milk')},
    work: const UnitOfWork.none(reason: 'the notes are in memory'),
  );

  test('a note that exists gives 200 with the contract of a note', () async {
    final res = await app.send(MkRequest.get('/notes/nte_1'));
    expect(res, hasStatus(200));
    expect(res, hasContract(Note.contract, isA<Note>().having((note) => note.text, 'text', 'Buy milk')));
  });

  test('a note that does not exist gives 404 with an issue', () async {
    final res = await app.send(MkRequest.get('/notes/nte_9'));
    expect(res, hasProblem(status: 404, issues: [hasIssue(code: 'cadence.not_found')]));
    expect(res.trace, visited([.routeMatched, .handle]));
  });
}
