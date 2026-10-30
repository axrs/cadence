import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_cbor/cadence_cbor.dart';
import 'package:cadence_contract/cadence_contract.dart' show SampleContract;
import 'package:cadence_doc_samples/concepts/architecture.dart';
import 'package:cadence_doc_samples/concepts/contracts.dart';
import 'package:cadence_doc_samples/concepts/versions.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  // #docregion round-trip
  test('a note gives the same Data back, through JSON and CBOR', () {
    expectRoundTrip(
      OutgoingNote.contract,
      [
        const OutgoingNote(id: 'nte_1', text: 'Buy milk', tags: ['home']),
      ],
      codecs: const [JsonCodec(), CborCodec()],
      arbitrary: 50, // Also 50 generated notes.
    );
  });

  test('the body of a new note refuses each wrong input with the correct issue', () {
    expectInvalidInputs(IncomingNoteBody.schema, count: 200);
  });

  Glados(OutgoingNote.contract.arbitrary).test('a generated note has a text that is not empty', (note) {
    expect(note.text, isNotEmpty);
  });
  // #enddocregion round-trip

  // #docregion rules-agree
  test('the rules of a note agree with its samples', () {
    expectRulesAgree(OutgoingNote.contract, runs: 200, seed: 7);
  });

  test('a sample gives Data for a test or a client', () {
    final notes = OutgoingNote.contract.samples(count: 3, seed: 1).valueOrNull!;
    expect(notes, hasLength(3));
  });
  // #enddocregion rules-agree

  // #docregion snapshots
  final routes = [Route.of(getVersionedNote, (NotesDeps deps) => GetVersionedNoteHandler(deps.notes))];

  test('the contracts of each version agree with the snapshots in test/contracts', () {
    expectContractSnapshots(routes, versions: notesVersions);
  });

  test('a new field in a response is not breaking, but a removed field is', () {
    Map<String, Object?> snapshot() => jsonDecode(contractSnapshot(routes)) as Map<String, Object?>;
    Map<String, Object?> fieldsOf(Map<String, Object?> s) =>
        (((((s['GetNote']! as Map)['responses']! as Map)['200']! as Map)['body']! as Map)['children']!
            as Map<String, Object?>);

    final added = snapshot();
    fieldsOf(added)['pinned'] = {'type': 'boolean'};
    expect(ContractDiff.of(snapshot(), added).isBreaking, isFalse);

    final removed = snapshot();
    fieldsOf(removed).remove('text');
    expect(ContractDiff.of(snapshot(), removed).breaking.single.pointer, '/GetNote/responses/200/body/children/text');
  });
  // #enddocregion snapshots

  // #docregion versions
  final app = MkApp<NotesDeps>(
    routes: routes,
    dependencies: (notes: NoteStore({'nte_1': const Note('Buy milk')})),
    versions: notesVersions,
    codecs: CodecRegistry(const [JsonCodec(), CborCodec()], fallback: const JsonCodec()),
    work: const UnitOfWork.none(reason: 'the notes are in memory'),
  );

  forEachVersion(getVersionedNote, versions: notesVersions, (version, versioned) async {
    final res = await app.send(versioned(MkRequest.get('/notes/nte_1')));
    expect(res, allOf(hasStatus(200), hasData(containsPair('text', 'Buy milk'))));
  });

  forEachCodec(['application/json', 'application/cbor'], (accept) {
    test('the same Data in each codec', () async {
      final res = await app.send(MkRequest.get('/notes/nte_1').accept(accept));
      expect(res, hasData(containsPair('text', 'Buy milk')));
    });
  });
  // #enddocregion versions
}
