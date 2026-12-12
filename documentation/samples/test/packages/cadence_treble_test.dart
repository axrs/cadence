import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/clients/notes_client.dart';
import 'package:cadence_doc_samples/clients/notes_contracts.dart';
import 'package:cadence_doc_samples/clients/notes_server.dart';
import 'package:cadence_doc_samples/concepts/architecture.dart' show Note;
import 'package:cadence_doc_samples/packages/cadence_treble.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:cadence_treble_test/cadence_treble_test.dart';
import 'package:test/test.dart';
import 'package:treble/mock.dart';
import 'package:treble/treble.dart' as treble;

// The tests of the README of `cadence_treble`.
void main() {
  test('the client of the README reads the real handlers and the answers of MkWire', () async {
    final mkApp = MkApp<SharedNotesDeps>(
      routes: sharedNotesRoutes,
      deps: (notes: {'nte_1': const Note('Buy milk')}, ids: MkIds(['nte_2'])),
      authenticator: MkAuthenticator.as('usr_ana'),
    );
    final wire = MkWire();
    // #docregion testing
    final client = CadenceClient(
      api: treble.Api(base: Uri.parse('https://notes.test'), wire: mkApp.wire),
    );
    wire.next(CadenceAnswer.problem(409, [Issue(const TextTaken('Buy milk'), at: IssuePath.body / 'text')]));
    // #enddocregion testing
    expect(await loadNote(client, 'nte_1'), isA<NoteLoaded>());
    expect(
      await submitNote(notesClient(Uri.parse('https://notes.test'), wire), 'Buy milk'),
      contains('/body/text'),
    );
  });

  test('a typed call shows the note', () async {
    final screen = NoteScreen();
    final wire = MkWire()..next(CadenceAnswer.of(200, Note.contract, const Note('Buy milk')));
    await showNote(wire, screen);
    expect(screen.shown, ['Buy milk']);
  });
}
