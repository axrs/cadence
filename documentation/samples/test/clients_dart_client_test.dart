import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/clients/notes_client.dart';
import 'package:cadence_doc_samples/clients/notes_contracts.dart';
import 'package:cadence_doc_samples/clients/notes_server.dart';
import 'package:cadence_doc_samples/concepts/architecture.dart' show Note;
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:cadence_treble_test/cadence_treble_test.dart';
import 'package:test/test.dart';
import 'package:treble/mock.dart';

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
