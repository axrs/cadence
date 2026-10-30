import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/concepts/architecture.dart';
import 'package:cadence_doc_samples/testing/handlers.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

// #docregion mock
/// The calls to a `NoteRepo`.
sealed class NoteRepoCall {}

final class FindNote extends NoteRepoCall {
  FindNote(this.id);
  final String id;
}

final class SaveNote extends NoteRepoCall {
  SaveNote(this.id, this.note);
  final String id;
  final Note note;
}

/// A recording mock: one queue for each answer type.
final class MkNoteRepo implements NoteRepo {
  final mkFind = MkQueue<NoteRepoCall, Checked<Note?>>(name: 'find');
  final mkSave = MkQueue<NoteRepoCall, Checked<void>>(name: 'save');

  @override
  Future<Checked<Note?>> find(String id) => mkFind.reply(FindNote(id));

  @override
  Future<Checked<void>> save(String id, Note note) => mkSave.reply(SaveNote(id, note));
}
// #enddocregion mock

void main() {
  // #docregion setup
  late MkNoteRepo notes;
  late MkApp<NoteRepoDeps> app;

  setUp(() {
    notes = MkNoteRepo();
    app = MkApp(
      routes: noteRepoRoutes,
      dependencies: (notes: notes, ids: MkIds(['nte_1', 'nte_2'])),
      authenticator: MkAuthenticator.as('usr_ana'),
      work: const UnitOfWork.none(reason: 'the store is a mock'),
    );
  });
  // #enddocregion setup

  // #docregion requests
  test('a note that exists gives 200 with the contract of a note', () async {
    notes.mkFind.next(MkReply.pass(const Note('Buy milk')), condition: isA<FindNote>());
    final res = await app.send(MkRequest.get('/notes/nte_1'));
    expect(res, hasStatus(200));
    expect(res, hasContract(Note.contract, isA<Note>().having((note) => note.text, 'text', 'Buy milk')));
    expect(res.trace, visited([.routeMatched, .handle]));
  });

  test('a missing note gives 404 with an issue', () async {
    notes.mkFind.next(MkReply.pass(null));
    final res = await app.send(MkRequest.get('/notes/nte_9'));
    expect(res, hasProblem(status: 404, issues: [hasIssue(code: 'cadence.not_found')]));
  });

  test('a new note gets the next id, a Location header and a log line', () async {
    notes.mkSave.next(MkReply.pass(null));
    final res = await app.send(MkRequest.post('/notes', data: {'text': 'Call Bo'}));
    expect(res, allOf(hasStatus(201), hasHeader('location', ['/notes/nte_1'])));
    expect(notes.mkSave.take(), isPass(isA<SaveNote>().having((call) => call.id, 'id', 'nte_1')));
    expect(app.logs, contains(hasLog(message: 'note.added', fields: {'noteId': 'nte_1'})));
  });

  test('a failure of the store gives 503', () async {
    notes.mkSave.next(MkReply.fail(const Unavailable()));
    final res = await app.send(MkRequest.post('/notes', data: {'text': 'Call Bo'}));
    expect(res, hasStatus(503));
    expect(notes.mkSave.verifyAllUsed(), isPass());
  });

  test('a body with a wrong field gives 422 at the pointer of the field', () async {
    final res = await app.send(MkRequest.post('/notes', data: {'text': 42}));
    expect(res, hasOnlyIssues([hasIssue(pointer: '/body/text')]));
    expect(res.trace, haltedAt(.fromContent));
  });
  // #enddocregion requests

  // #docregion samples
  test('a sample request from the rules of the endpoint gives 201', () async {
    notes.mkSave.next(MkReply.pass(null));
    final request = MkRequest.sample(addNote, seed: 3).valueOrNull!;
    expect(await app.send(request), hasStatus(201));
  });

  test('a sample note is a value of the contract of the response', () {
    expect(sampleOutgoing(addNote, status: 201, seed: 3), isPass(isA<Note>()));
  });
  // #enddocregion samples

  // #docregion probe
  test('a probe runs one handler with no routes, and with no request', () async {
    final probe = HandlerProbe(getNote, FindNoteHandler(notes));
    notes.mkFind.next(MkReply.pass(const Note('Pay rent')));
    final reply = await probe.run('nte_2');
    expect(reply, isA<Respond>().having((respond) => respond.status, 'status', 200));
    expect(notes.mkFind.take(), isPass(isA<FindNote>().having((call) => call.id, 'id', 'nte_2')));
  });
  // #enddocregion probe
}
