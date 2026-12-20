import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/clients/notes_client.dart';
import 'package:cadence_doc_samples/clients/notes_contracts.dart';
import 'package:cadence_doc_samples/clients/notes_contracts.responses.g.dart';
import 'package:cadence_doc_samples/clients/notes_server.dart';
import 'package:cadence_doc_samples/concepts/architecture.dart' show Note;
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:cadence_treble_test/cadence_treble_test.dart';
import 'package:test/test.dart';
import 'package:treble/mock.dart';
import 'package:treble/treble.dart' as treble;

void main() {
  // #docregion app
  group('against the real handlers', () {
    late CadenceClient client;

    setUp(() {
      final app = MkApp<SharedNotesDeps>(
        routes: sharedNotesRoutes,
        deps: (notes: {'nte_1': const Note('Buy milk')}, ids: MkIds(['nte_2'])),
        authenticator: MkAuthenticator.as('usr_ana'),
      );
      client = notesClient(Uri.parse('https://notes.test'), app.wire);
    });

    test('a note loads with its ETag, and a missing note is missing', () async {
      expect(await loadNote(client, 'nte_1'), isA<NoteLoaded>().having((v) => v.note.text, 'text', 'Buy milk'));
      expect(await loadNote(client, 'nte_9'), isA<NoteMissing>());
    });

    test('a taken text comes back as the kind of the server, at its field', () async {
      expect(await submitNote(client, 'Call mum'), isEmpty);
      final fields = await submitNote(client, 'Buy milk');
      expect(fields['/body/text']!.single.kind, isA<TextTaken>().having((k) => k.text, 'text', 'Buy milk'));
    });
  });
  // #enddocregion app

  // #docregion issues
  group('the issues of a new note', () {
    late MkWire wire;
    late CadenceClient client;

    setUp(() {
      wire = MkWire();
      client = notesClient(Uri.parse('https://notes.test'), wire);
    });

    test('a taken text shows at its field, and a full notebook shows on the form', () async {
      wire
        ..next(CadenceAnswer.problem(409, [Issue(const TextTaken('Buy milk'), at: IssuePath.body / 'text')]))
        ..next(CadenceAnswer.problem(409, [Issue(const NotebookFull(100))]));
      expect(await saveNote(client, 'Buy milk'), {'/body/text': 'You already have the note "Buy milk".'});
      expect(await saveNote(client, 'Call mum'), {'': 'The notebook is full. Its limit is 100 notes.'});
    });

    test('an issue of an interceptor and the code of a newer server show a text too', () async {
      wire
        ..next(CadenceAnswer.problem(400, [Issue(const AppTooOld(7))]))
        ..next(CadenceAnswer.problem(409, [Issue(UnknownIssue('notes.archived', const {}, status: 409))]));
      expect(await saveNote(client, 'Call mum'), {'': 'Update the app to save notes.'});
      expect(await saveNote(client, 'Call mum'), {'': 'The server refused the note (notes.archived).'});
    });
  });
  // #enddocregion issues

  test('each kind has a text with no generated class', () async {
    final wire = MkWire()
      ..next(
        CadenceAnswer.problem(409, [
          Issue(const TextTaken('Buy milk')),
          Issue(const NotebookFull(100)),
          Issue(UnknownIssue('notes.archived', const {}, status: 409)),
          Issue(const Required()),
        ]),
      );
    final result = await createNoteTyped(
      notesClient(Uri.parse('https://notes.test'), wire),
      const IncomingCreateNote(Note('Buy milk')),
    );
    final problem = ((result as treble.Ok<CreateNoteResponse>).value as CreateNoteProblem).problem;
    expect(textsOf(problem), [
      'You already have the note "Buy milk".',
      'The notebook is full. Its limit is 100 notes.',
      'The server refused the note (notes.archived).',
      'The note is not correct.',
    ]);
  });

  test('a full notebook takes no new note', () async {
    final app = MkApp<SharedNotesDeps>(
      routes: sharedNotesRoutes,
      deps: (notes: {for (var i = 0; i < 100; i++) 'nte_$i': Note('Note $i')}, ids: MkIds(['nte_100'])),
      authenticator: MkAuthenticator.as('usr_ana'),
    );
    final client = notesClient(Uri.parse('https://notes.test'), app.wire);
    expect(await saveNote(client, 'Buy milk'), {'': 'The notebook is full. Its limit is 100 notes.'});
  });

  // #docregion wire
  group('with answers of MkWire', () {
    late MkWire wire;
    late CadenceClient client;

    setUp(() {
      wire = MkWire();
      client = notesClient(Uri.parse('https://notes.test'), wire);
    });

    test('a 500 shows the request id for support', () async {
      wire.next(CadenceAnswer.problem(500, [Issue(const Unexpected('the database failed'))], requestId: 'req_42'));
      expect(await loadNote(client, 'nte_1'), isA<NoteFailed>().having((v) => v.reference, 'reference', 'req_42'));
    });

    test('the body of an answer is encoded with the real contract', () async {
      wire.next(CadenceAnswer.of(200, Note.contract, const Note('Buy milk'), headers: {'etag': '"1"'}));
      expect(await loadNote(client, 'nte_1'), isA<NoteLoaded>().having((v) => v.etag, 'etag', '"1"'));
    });
  });
  // #enddocregion wire
}
