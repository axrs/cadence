import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/concepts/architecture.dart';
import 'package:cadence_doc_samples/testing/handlers.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// A store of notes in memory, with no recording.
final class FakeNoteRepo implements NoteRepo {
  FakeNoteRepo([Map<String, Note> seed = const {}]) : notes = {...seed};

  final Map<String, Note> notes;

  @override
  Future<Checked<Note?>> find(String id) async => Pass(notes[id]);

  @override
  Future<Checked<void>> save(String id, Note note) async {
    notes[id] = note;
    return Checked.ok;
  }
}

/// The route of `GET /notes/:noteId`.
final getNoteRoute = Route<String, NoteRepoDeps>.of(getNote, (deps) => FindNoteHandler(deps.notes));

// The tests of the README of `cadence_test`.
void main() {
  late NoteRepoDeps deps;
  late FakeNoteRepo store;

  setUp(() {
    store = FakeNoteRepo({'nte_1': const Note('Buy milk')});
    deps = (notes: store, ids: MkIds(['nte_2']));
  });

  test('an app in memory answers a request', () async {
    // #docregion app
    final app = MkApp(routes: [getNoteRoute], dependencies: (notes: store, ids: MkIds(['nte_2'])));
    final res = await app.send(MkRequest.get('/notes/nte_1'));
    expect(res, allOf(hasStatus(200), hasContract(Note.contract)));
    // #enddocregion app
  });

  test('the fake unit of work records each step', () async {
    final routes = [getNoteRoute];
    // #docregion work
    final work = FakeUnitOfWork<NoteRepoDeps>();
    final app = MkApp(routes: routes, dependencies: deps, work: work);
    await app.send(MkRequest.get('/notes/nte_1'));
    expect(work.log, ['begin#1', 'commit#1']);
    expect(work.verify(), isPass());
    // #enddocregion work
  });

  test('the matchers read the response of an App', () async {
    final app = App.build(routes: [getNoteRoute], root: deps).valueOrNull!;
    // #docregion matchers
    final res = await MkResponse.read(await app.handle(MkRequest.get('/notes/nte_1').toRaw().valueOrNull!));
    expect(res, allOf(hasStatus(200), hasContract(Note.contract), hasHeader('x-request-id', isNotEmpty)));
    // #enddocregion matchers
  });
}
