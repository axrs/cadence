/// Tests of the samples of the guide to upgrades between versions of cadence.
library;

import 'package:cadence_cli/cadence_cli.dart';
import 'package:test/test.dart';

// #docregion codemod
/// A codemod for a rename. The list `codemods` is empty; this one is an example.
const renameReject = RenameIdentifier(
  name: 'rename_reject',
  package: 'cadence',
  version: '2.0.0',
  from: 'Reject',
  to: 'Refuse',
);
// #enddocregion codemod

void main() {
  // #docregion before-after
  test('the codemod changes each full identifier, and not a longer name', () {
    const before = '''
Reply<OutgoingNote> missing() => Reject(Issues.of(const NotFound(resource: 'note')));
final rejected = RejectCount();
''';
    const after = '''
Reply<OutgoingNote> missing() => Refuse(Issues.of(const NotFound(resource: 'note')));
final rejected = RejectCount();
''';
    expect(renameReject.apply(before), after);
    expect(renameReject.apply(after), isNull);
  });
  // #enddocregion before-after

  // #docregion versions
  test('an upgrade runs each codemod whose version it goes past', () {
    const all = [renameReject];
    expect(codemodsFor(all, {'cadence': '1.4.0'}, {'cadence': '2.0.0'}), [renameReject]);
    expect(codemodsFor(all, {'cadence': '1.4.0'}, {'cadence': '1.5.0'}), isEmpty);
    expect(codemodsFor(all, {'cadence': '2.0.0'}, {'cadence': '2.0.1'}), isEmpty);
  });
  // #enddocregion versions

  test('a pre-release comes before its release', () {
    expect(compareVersions('0.2.0-dev.1', '0.2.0'), isNegative);
    expect(compareVersions('0.1.9', '0.1.10'), isNegative);
  });
}
