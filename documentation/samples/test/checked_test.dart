import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/concepts/checked.dart';
import 'package:test/test.dart';

void main() {
  test('parsePort gives the port, or the issues', () {
    expect(describe(parsePort('8080')), 'port 8080');
    expect(describe(parsePort('http')), 'issues: cadence.invalid_format');
    expect(describe(parsePort('70000')), 'issues: cadence.too_large');
  });

  test('localServer maps a Pass, and keeps the issues of a Fail', () {
    expect(localServer('8080').valueOrNull, Uri.parse('http://localhost:8080'));
    expect(localServer('http').issuesOrNull?.single.code, 'cadence.invalid_format');
  });

  test('checkEdit gives each issue, and the earliest node of the diagram decides the status', () {
    expect(checkEdit('nte_1', locked: false, text: 'Buy milk'), same(Checked.ok));
    final both = checkEdit('nte_1', locked: true, text: '').issuesOrNull!;
    expect([for (final issue in both) issue.code], ['notes.locked', 'cadence.too_small']);
    expect(both.status, 422);
    expect(checkEdit('nte_1', locked: true, text: 'Buy milk').issuesOrNull!.status, 409);
  });

  test('the problem document has the public issues, with their messages', () {
    expect(problemOf(checkEdit('nte_1', locked: true, text: '').issuesOrNull!), {
      'type': 'about:blank',
      'title': 'The request cannot be processed',
      'status': 422,
      'requestId': 'req_1',
      'issues': [
        {
          'code': 'notes.locked',
          'source': 'resource',
          'message': 'The request conflicts with the current state',
          'params': {'noteId': 'nte_1'},
        },
        {
          'code': 'cadence.too_small',
          'source': 'body',
          'pointer': '/body/text',
          'message': 'Must be at least 1 character',
          'params': {'measure': 'length', 'limit': 1, 'inclusive': true},
        },
      ],
    });
  });

  test('an internal issue shows only cadence.internal, with 500', () {
    final problem = problemOf(Issues.of(Issue(Unexpected(StateError('the disk is full'), StackTrace.empty))));
    expect(problem['status'], 500);
    expect(problem['issues'], [
      {'code': 'cadence.internal', 'source': 'internal', 'message': 'An internal error occurred'},
    ]);
  });
}
