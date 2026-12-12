import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/clients/compatibility.dart';
import 'package:cadence_doc_samples/clients/notes_client.dart';
import 'package:cadence_doc_samples/clients/notes_contracts.dart';
import 'package:cadence_doc_samples/concepts/architecture.dart' show Note;
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_treble_test/cadence_treble_test.dart';
import 'package:test/test.dart';

void main() {
  // #docregion test
  test('a client of the last release reads the response of the next release', () async {
    final newer = MkApp<Map<String, Note>>(
      routes: newerRoutes,
      deps: {'nte_1': const Note('Buy milk')},
      work: const UnitOfWork.none(reason: 'the notes are in memory'),
    );
    final client = notesClient(Uri.parse('https://notes.test'), newer.wire);
    expect(await loadNote(client, 'nte_1'), isA<NoteLoaded>().having((v) => v.note.text, 'text', 'Buy milk'));
  });

  test('the diff of the snapshots agrees: a new outgoing field is not breaking', () {
    Map<String, Object?> snapshot(Iterable<Route<Object?, Object?>> routes) =>
        jsonDecode(contractSnapshot(routes)) as Map<String, Object?>;
    final last = snapshot([Route.of(fetchNote, (_) => throw UnimplementedError())]);
    final next = snapshot(newerRoutes);

    final diff = ContractDiff.of(last, next);
    expect(diff.isBreaking, isFalse);
    expect(diff.nonBreaking.map((change) => change.reason), contains('a new outgoing field'));
  });
  // #enddocregion test
}
