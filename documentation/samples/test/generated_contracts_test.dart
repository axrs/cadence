/// Tests of the samples of the guide to generated contracts.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/guides/generated_contracts.dart';
import 'package:cadence_doc_samples/guides/hand_written_contracts.dart';
import 'package:test/test.dart';

void main() {
  final createdAt = DateTime.utc(2026, 12, 9, 10);

  // #docregion test
  test('the generated contract and the hand-written twin give the same Data and the same description', () {
    final generated = OutgoingNote(id: 'n_1', title: 'Milk', colour: .yellow, createdAt: createdAt);
    final twin = HandWrittenNote(id: 'n_1', title: 'Milk', colour: .yellow, createdAt: createdAt);
    expect(OutgoingNote.contract.toData(generated), HandWrittenNote.contract.toData(twin));
    expect(OutgoingNote.contract.schema.describe(), HandWrittenNote.contract.schema.describe());
  });
  // #enddocregion test

  test('the outgoing contract writes the wire key and the wire name', () {
    final data = OutgoingNote.contract.toData(
      OutgoingNote(id: 'n_1', title: 'Milk', colour: .yellow, createdAt: createdAt),
    );
    expect(data, containsPair('colour', 'light_yellow'));
    expect(data, containsPair('created_at', DataTimestamp(createdAt)));
  });

  test('the request contract reads the path, the query and the body, with the defaults', () {
    final parsed = IncomingCreateNote.contract.parse(
      const RequestParts(path: {'boardId': 'b1'}, body: DecodedBody({'title': '  Milk '})),
    );
    expect(
      parsed.valueOrNull,
      const IncomingCreateNote(
        boardId: 'b1',
        dryRun: false,
        body: IncomingCreateNoteBody(title: 'Milk'),
      ),
    );
  });

  test('a request of a body only reads the body, needs it, and makes the parts of a client', () {
    expect(
      incomingCreateInboxNote.parse(const RequestParts(body: DecodedBody({'title': 'Milk'}))).valueOrNull,
      const IncomingCreateNoteBody(title: 'Milk'),
    );
    expect(
      [
        for (final issue in incomingCreateInboxNote.parse(const RequestParts()).issuesOrNull ?? const <Issue>[])
          issue.pointer,
      ],
      ['/body'],
    );
    expect(
      incomingCreateInboxNote.toRequest?.call(const IncomingCreateNoteBody(title: 'Milk')).body,
      containsPair('title', 'Milk'),
    );
  });

  test('the request contract gives each issue at once', () {
    final parsed = IncomingCreateNote.contract.parse(
      const RequestParts(
        path: {'boardId': 'b1'},
        query: {
          'dry_run': ['maybe'],
        },
        body: DecodedBody({'title': '', 'colour': 'red', 'extra': 1}),
      ),
    );
    expect(
      [for (final issue in parsed.issuesOrNull ?? const <Issue>[]) '${issue.code} ${issue.pointer}'],
      unorderedEquals([
        'cadence.type_mismatch /query/dry_run',
        'cadence.too_small /body/title',
        'cadence.not_one_of /body/colour',
        'cadence.unknown_field /body/extra',
      ]),
    );
  });

  test('the generated members give a copy and equality', () {
    const body = IncomingCreateNoteBody(title: 'Milk');
    expect(body.copyWith(pinned: true), const IncomingCreateNoteBody(title: 'Milk', pinned: true));
    expect(body.toString(), contains('Milk'));
  });

  test('a change keeps a missing key, clears a null, and needs the latitude and the longitude together', () {
    final change = IncomingNoteChange.contract.parse({'colour': null, 'latitude': 1.5, 'longitude': 2.5});
    expect(
      change.valueOrNull,
      const IncomingNoteChange(colour: .cleared(), latitude: .set(1.5), longitude: .set(2.5)),
    );
    final partial = IncomingNoteChange.contract.parse({'title': null, 'latitude': 1.5});
    expect(
      [for (final issue in partial.issuesOrNull ?? const <Issue>[]) '${issue.code} ${issue.at.pointer}'],
      ['cadence.null_not_allowed /title', 'cadence.inconsistent /longitude'],
    );
  });

  test('toRequest gives the parts that a client sends', () {
    final client = IncomingCreateNote.contract.toRequest!(
      const IncomingCreateNote(
        boardId: 'b1',
        dryRun: true,
        body: IncomingCreateNoteBody(title: 'Milk'),
      ),
    );
    expect(client.path, {'boardId': 'b1'});
    expect(client.query, {'dry_run': 'true'});
    expect(client.body, {'title': 'Milk', 'colour': 'light_yellow', 'pinned': null});
  });
}
