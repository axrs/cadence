@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/test_issue.dart';

/// Compares [data] as JSON with the golden file [name].
///
/// Set the environment variable `UPDATE_GOLDENS` to write the file again. Review the change before you commit it.
void expectGolden(Object? data, String name) {
  final file = File('test/golden/$name.json');
  final json = '${const JsonEncoder.withIndent('  ').convert(data)}\n';
  if (Platform.environment.containsKey('UPDATE_GOLDENS')) {
    file.writeAsStringSync(json);
  }
  expect(file.existsSync(), isTrue, reason: 'The golden file ${file.path} does not exist. Set UPDATE_GOLDENS.');
  expect(json, file.readAsStringSync().replaceAll('\r\n', '\n'), reason: 'The problem shape changed: ${file.path}');
}

void main() {
  final invalid = Issues.of(
    Issue(
      const TooSmall(Bound(measure: Measure.length, limit: 1)),
      at: IssuePath.body / 'name',
      received: const Recorded(''),
    ),
    [
      Issue(const UnknownField('nmae'), at: IssuePath.body / 'nmae', hint: const DidYouMean('name')),
      Issue(
        const InvalidFormat(Format.pattern('product_id')),
        at: IssuePath.path / 'productId',
        hint: const Expected('prd_01JEXAMPLE0000000000000000'),
      ),
    ],
  );

  group('golden', () {
    test('a 400 with issues from the body and the path', () {
      expectGolden(Problem.toData(invalid, requestId: 'req_1'), 'problem_400');
    });

    test('a 403 without a pointer', () {
      expectGolden(
        Problem.toData(Issues.single(const Forbidden(permission: 'refunds.create')), requestId: 'req_2'),
        'problem_403',
      );
    });

    test('an internal 500 shows only cadence.internal', () {
      final issues = Issues.of(Issue(Unexpected(StateError('db password is hunter2'))), [
        Issue(const Required(), at: IssuePath.body / 'name'),
      ]);
      expectGolden(Problem.toData(issues, requestId: 'req_3'), 'problem_500');
    });

    test('a union with causes, a warning and every kind of hint', () {
      final issues = Issues.of(
        Issue(
          const NoVariantMatched(),
          at: IssuePath.body / 'payment',
          causes: Issues.of(Issue(const Required(), at: IssuePath.body / 'payment' / 'card'), [
            Issue(const Required(), at: IssuePath.body / 'payment' / 'iban'),
          ]),
        ),
        [
          Issue(const NotOneOf(['a', 'b']), at: IssuePath.query / 'sort', hint: const AllowedValues(['a', 'b'])),
          Issue(const Inconsistent(['startsAt', 'endsAt'], 'endsAfterStart'), hint: const Because('ends first')),
          Issue(const Unavailable(), hint: const RetryAfter(Duration(seconds: 30)), severity: Severity.warning),
        ],
      );
      expectGolden(Problem.toData(issues, status: 400, title: 'The request is invalid'), 'problem_causes');
    });
  });

  group('toData', () {
    test('has the keys in a fixed sequence', () {
      expect(Problem.toData(invalid, requestId: 'r', title: 't').keys, [
        'type',
        'title',
        'status',
        'requestId',
        'issues',
      ]);
    });

    test('leaves out the request id when there is none', () {
      expect(Problem.toData(Issues.single(const Conflict())).keys, ['type', 'title', 'status', 'issues']);
    });

    test('takes the title from the messages unless the caller gives one', () {
      expect(Problem.toData(invalid)['title'], 'The request is invalid');
      expect(Problem.toData(invalid, status: 422)['title'], 'The request cannot be processed');
      expect(Problem.toData(invalid, title: 'Bad')['title'], 'Bad');
    });

    test('uses the messages that the caller gives', () {
      final data = Problem.toData(invalid, messages: const _Shouting());
      expect(data['title'], 'TITLE 400');
      expect((data['issues']! as List<Object?>).first, containsPair('message', 'CADENCE.TOO_SMALL'));
    });

    test('takes the status from the issues unless the caller gives one', () {
      expect(Problem.toData(invalid)['status'], 400);
      expect(Problem.toData(invalid, status: 422)['status'], 422);
    });

    test('is Data', () {
      expect(Data.isData(Problem.toData(invalid, requestId: 'r')), isTrue);
    });
  });

  group('issueToData', () {
    test('has a message only when the caller gives the messages', () {
      expect(Problem.issueToData(Issue(const Required())), isNot(contains('message')));
      expect(
        Problem.issueToData(Issue(const Required()), messages: const EnglishIssueMessages()),
        containsPair('message', 'Required'),
      );
    });

    test('leaves out the pointer, params, received, hint and severity when there are none', () {
      expect(Problem.issueToData(Issue(const Conflict())), {'code': 'cadence.conflict', 'source': 'resource'});
    });

    test('shows a received value that is not Data as its debug form', () {
      final data = Problem.issueToData(Issue(issue('x').kind, received: Recorded(DateTime.utc(2026))));
      expect(data['received'], '<not data: DateTime>');
    });

    test('does not show a redacted or an unrecorded value', () {
      expect(Problem.issueToData(Issue(const Required(), received: const Redacted(5))), isNot(contains('received')));
      expect(Problem.issueToData(Issue(const Required())), isNot(contains('received')));
    });

    test('a received null is shown', () {
      expect(
        Problem.issueToData(Issue(const NullNotAllowed(), received: const Recorded(null))),
        containsPair('received', null),
      );
    });
  });
}

final class _Shouting implements IssueMessages {
  const _Shouting();

  @override
  String message(Issue issue) => issue.code.toUpperCase();

  @override
  String title(int status) => 'TITLE $status';
}
