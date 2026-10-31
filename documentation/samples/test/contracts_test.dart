import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/concepts/contracts.dart';
import 'package:test/test.dart';

/// The code and the pointer of each issue of [result].
List<String> issuesOf(Checked<Object?> result) => [
  for (final issue in result.issuesOrNull ?? const <Issue>[]) '${issue.code} ${issue.pointer}',
];

void main() {
  test('a merge patch keeps, clears and sets each field, and a place needs both of its fields', () {
    final patch = IncomingNotePatch.schema.parse({'remindAt': null, 'text': 'Buy oat milk'}).valueOrNull!;
    expect(
      (patch.text, patch.remindAt, patch.latitude),
      (
        const Patch.set('Buy oat milk'),
        const Patch<DateTime>.cleared(),
        const Patch<double>.absent(),
      ),
    );
    expect(issuesOf(IncomingNotePatch.schema.parse({'text': null, 'latitude': 52.1})), [
      'cadence.null_not_allowed /body/text',
      'cadence.inconsistent /body/longitude',
    ]);
    expect(IncomingNotePatch.endpoint.consumes, {'application/merge-patch+json', 'application/json'});
  });

  test('the body rule trims the text and gives the defaults', () {
    final body = IncomingNoteBody.schema.parse({'text': '  Buy milk '}).valueOrNull!;
    expect((body.text, body.color, body.remindAt), ('Buy milk', NoteColor.plain, null));
    expect(body.tags, isEmpty);
  });

  test('the body rule gives each issue of the object', () {
    expect(
      issuesOf(
        IncomingNoteBody.schema.parse({
          'text': 'Hi',
          'tags': ['a', 'a'],
          'color': 'blue',
          'extra': 1,
        }),
      ),
      ['cadence.duplicate_item /body/tags/1', 'cadence.not_one_of /body/color', 'cadence.unknown_field /body/extra'],
    );
  });

  test('the request contract reads the path, the query and the body, and gives their issues together', () {
    final bad = IncomingPutNote.contract.parse(
      const RequestParts(
        path: {'noteId': 'note-1'},
        query: {
          'notify': ['yes'],
        },
        body: DecodedBody({'text': ''}),
      ),
    );
    expect(issuesOf(bad), [
      'cadence.invalid_format /path/noteId',
      'cadence.type_mismatch /query/notify',
      'cadence.too_small /body/text',
    ]);
    final good = IncomingPutNote.contract.parse(
      const RequestParts(
        path: {'noteId': 'nte_1'},
        query: {
          'notify': ['true'],
        },
        body: DecodedBody({'text': 'x'}),
      ),
    );
    expect((good.valueOrNull!.noteId, good.valueOrNull!.notify), ('nte_1', true));
  });

  test('the union chooses the variant by its type', () {
    expect(IncomingAfterReminder.schema.parse({'type': 'snooze', 'minutes': 30}).valueOrNull, isA<SnoozeAfter>());
    expect(issuesOf(IncomingAfterReminder.schema.parse({'type': 'snooze', 'minutes': 2})), [
      'cadence.too_small /body/minutes',
    ]);
    expect(issuesOf(IncomingAfterReminder.schema.parse({'type': 'delete'})), ['cadence.not_one_of /body/type']);
  });

  test('an outgoing value that breaks its contract is a ContractViolation', () {
    expect(OutgoingNote.contract.encode(const OutgoingNote(id: 'nte_1', text: 'x', tags: [])).isPass, isTrue);
    final bad = OutgoingNote.contract.encode(const OutgoingNote(id: 'nte_1', text: '', tags: []));
    expect(bad.issuesOrNull!.single.code, 'cadence.contract_violation');
    expect(OutgoingNote.contract.describe().toData(), containsPair('name', 'OutgoingNote'));
  });
}
