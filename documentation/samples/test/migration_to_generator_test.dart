/// Tests of the samples of the guide to moving contracts to the generator.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/migration/to_generator_after.dart' as after;
import 'package:cadence_doc_samples/migration/to_generator_before.dart' as before;
import 'package:test/test.dart';

/// Gives the code and the pointer of each issue of [result].
List<String> issuesOf(Checked<Object?> result) => [
  for (final issue in result.issuesOrNull ?? const <Issue>[]) '${issue.code} ${issue.pointer}',
];

void main() {
  // #docregion same
  test('the generated contracts have the same description as the hand-written contracts', () {
    expect(
      after.IncomingRenameNote.contract.describe().toData(),
      before.IncomingRenameNote.contract.describe().toData(),
    );
    expect(
      after.IncomingRenameBody.contract.describe().toData(),
      before.IncomingRenameBody.contract.describe().toData(),
    );
  });
  // #enddocregion same

  test('both contracts read the same request', () {
    const parts = RequestParts(
      path: {'noteId': 'nte_1'},
      query: {
        'notify': ['true'],
      },
      body: DecodedBody({'title': ' Milk '}),
    );
    final old = before.IncomingRenameNote.contract.parse(parts).valueOrNull!;
    final now = after.IncomingRenameNote.contract.parse(parts).valueOrNull!;
    expect((now.noteId, now.notify, now.body.title), (old.noteId, old.notify, old.body.title));
  });

  test('both contracts give the same issues', () {
    const parts = RequestParts(
      path: {'noteId': 'note-1'},
      query: {
        'notify': ['maybe'],
      },
      body: DecodedBody({'title': ''}),
    );
    expect(
      issuesOf(after.IncomingRenameNote.contract.parse(parts)),
      issuesOf(before.IncomingRenameNote.contract.parse(parts)),
    );
  });

  test('the generated contract also gives toRequest, which the hand-written contract did not have', () {
    expect(before.IncomingRenameNote.contract.toRequest, isNull);
    final client = after.IncomingRenameNote.contract.toRequest!(
      const after.IncomingRenameNote(
        noteId: 'nte_1',
        notify: false,
        body: after.IncomingRenameBody(title: 'Milk'),
      ),
    );
    expect(client.path, {'noteId': 'nte_1'});
  });
}
