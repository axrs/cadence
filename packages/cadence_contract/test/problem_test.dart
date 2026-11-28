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
      const TooSmall(Bound(measure: .length, limit: 1)),
      at: IssuePath.body / 'name',
      received: const Recorded(''),
    ),
    rest: [
      Issue(const UnknownField('nmae'), at: IssuePath.body / 'nmae', hint: const DidYouMean('name')),
      Issue(
        const InvalidFormat(Format.pattern('product_id')),
        at: IssuePath.path / 'productId',
        hint: const Expected('prd_01JEXAMPLE0000000000000000'),
      ),
    ],
  );

  group('golden', () {
    test('a 422 with issues from the body and the path', () {
      expectGolden(Problem.toData(invalid, requestId: 'req_1'), 'problem_422');
    });

    test('a 403 without a pointer', () {
      expectGolden(
        Problem.toData(Issues.single(const Forbidden(permission: 'refunds.create')), requestId: 'req_2'),
        'problem_403',
      );
    });

    test('an internal 500 shows only cadence.internal', () {
      final issues = Issues.of(
        Issue(Unexpected(StateError('db password is hunter2'))),
        rest: [
          Issue(const Required(), at: IssuePath.body / 'name'),
        ],
      );
      expectGolden(Problem.toData(issues, requestId: 'req_3'), 'problem_500');
    });

    test('showInternal puts every issue into the causes of cadence.internal', () {
      final issues = Issues.of(
        Issue(Unexpected(StateError('db password is hunter2'))),
        rest: [
          Issue(const Required(), at: IssuePath.body / 'name'),
        ],
      );
      final shown = Problem.toData(issues, requestId: 'req_3', showInternal: true);
      final issue = (shown['issues']! as List).single as Map;
      expect(issue['code'], 'cadence.internal');
      expect(
        [for (final cause in issue['causes']! as List) (cause as Map)['code']],
        [
          'cadence.unexpected',
          'cadence.required',
        ],
      );
      expect(jsonEncode(shown), isNot(contains('hunter2')));
    });

    test('showInternal does not change a problem with no internal issue', () {
      final issues = Issues.single(const Required(), at: IssuePath.body / 'name');
      expect(Problem.toData(issues, showInternal: true), Problem.toData(issues));
    });

    test('a union with causes, a warning and every kind of hint', () {
      final issues = Issues.of(
        Issue(
          const NoVariantMatched(),
          at: IssuePath.body / 'payment',
          causes: Issues.of(
            Issue(const Required(), at: IssuePath.body / 'payment' / 'card'),
            rest: [
              Issue(const Required(), at: IssuePath.body / 'payment' / 'iban'),
            ],
          ),
        ),
        rest: [
          Issue(const NotOneOf(['a', 'b']), at: IssuePath.query / 'sort', hint: const AllowedValues(['a', 'b'])),
          Issue(const Inconsistent(['startsAt', 'endsAt'], 'endsAfterStart'), hint: const Because('ends first')),
          Issue(const Unavailable(), hint: const RetryAfter(Duration(seconds: 30)), severity: .warning),
        ],
      );
      expectGolden(Problem.toData(issues, status: 400, title: 'The request is invalid'), 'problem_causes');
    });

    test('received values are bounded', () {
      final issues = Issues.of(
        Issue(const Required(), at: IssuePath.body / 'note', received: Recorded('x' * 70)),
        rest: [
          Issue(const InvalidFormat(.uuid), at: IssuePath.header / 'x-request-id', received: const Recorded('abc')),
          Issue(const InvalidFormat(.uuid), at: IssuePath.cookie / 'session', received: const Recorded('abc')),
          Issue(
            const TooSmall(Bound(measure: .length, limit: 8)),
            at: IssuePath.body / 'password',
            received: const Recorded('hunter2'),
          ).redacted(),
          Issue(const NotOneOf(['a']), at: IssuePath.query / 'tags', received: const Recorded(['b', 'c'])),
          Issue(const NotOneOf(['a']), at: IssuePath.body / 'big', received: Recorded(List.filled(20, 'long'))),
        ],
      );
      expectGolden(Problem.toData(issues, requestId: 'req_4'), 'problem_received');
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
      expect(Problem.toData(invalid)['title'], 'The request cannot be processed');
      expect(Problem.toData(invalid, status: 400)['title'], 'The request is invalid');
      expect(Problem.toData(invalid, title: 'Bad')['title'], 'Bad');
    });

    test('uses the messages that the caller gives', () {
      final data = Problem.toData(invalid, messages: const _Shouting());
      expect(data['title'], 'TITLE 422');
      expect((data['issues']! as List<Object?>).first, containsPair('message', 'CADENCE.TOO_SMALL'));
    });

    test('uses the English messages if the messages of the caller throw', () {
      final data = Problem.toData(invalid, messages: const _Throwing());
      expect(data['title'], const EnglishIssueMessages().title(422));
      final english = const EnglishIssueMessages().message(invalid.first);
      expect((data['issues']! as List<Object?>).first, containsPair('message', english));
    });

    test('takes the status from the issues unless the caller gives one', () {
      expect(Problem.toData(invalid)['status'], 422);
      expect(Problem.toData(invalid, status: 400)['status'], 400);
    });

    test('is Data', () {
      expect(Data.isData(Problem.toData(invalid, requestId: 'r')), isTrue);
    });
  });

  group('namespace', () {
    test('publicCode changes only the codes of the framework', () {
      expect(Problem.publicCode('cadence.not_found', namespace: 'shop'), 'shop.not_found');
      expect(Problem.publicCode('shop.sku_taken', namespace: 'acme'), 'shop.sku_taken');
      expect(Problem.publicCode('cadencex.thing', namespace: 'shop'), 'cadencex.thing');
      expect(Problem.publicCode('cadence.not_found'), 'cadence.not_found');
    });

    test('toData gives each code and each cause in the namespace', () {
      final issues = Issues.of(
        Issue(Unexpected(StateError('broken'))),
        rest: [
          Issue(const Required(), at: IssuePath.body / 'name'),
        ],
      );
      final shown = Problem.toData(issues, showInternal: true, namespace: 'shop');
      final issue = (shown['issues']! as List).single as Map;
      expect(issue['code'], 'shop.internal');
      expect(
        [for (final cause in issue['causes']! as List) (cause as Map)['code']],
        ['shop.unexpected', 'shop.required'],
      );
    });

    test('namespacePattern accepts only a lowercase name', () {
      for (final good in ['cadence', 'shop', 'my_shop2']) {
        expect(Problem.namespacePattern.hasMatch(good), isTrue, reason: good);
      }
      for (final bad in ['', 'Shop', '2shop', 'shop.v2', 'my-shop', '_shop']) {
        expect(Problem.namespacePattern.hasMatch(bad), isFalse, reason: bad);
      }
    });
  });

  group('received in a problem', () {
    List<Object?> receivedIn(Issue issue) => [
      for (final data in Problem.toData(Issues.of(issue))['issues']! as List<Object?>) (data! as Map)['received'],
    ];

    test('a text of 64 characters is not cut, and a longer text is cut', () {
      expect(receivedIn(Issue(const Required(), received: Recorded('a' * 64))), ['a' * 64]);
      expect(receivedIn(Issue(const Required(), received: Recorded('a' * 65))), ['${'a' * 64}…']);
    });

    test('a cut does not split a character outside the basic plane', () {
      final cut = receivedIn(Issue(const Required(), received: Recorded('😀' * 70))).single! as String;
      expect(cut, '${'😀' * 64}…');
    });

    test('numbers, flags and null are shown as they are', () {
      expect(receivedIn(Issue(const Required(), received: Recorded(BigInt.two.pow(80)))), [BigInt.two.pow(80)]);
      expect(receivedIn(Issue(const Required(), received: const Recorded(12.5))), [12.5]);
      expect(receivedIn(Issue(const Required(), received: const Recorded(null))), [null]);
    });

    test('a cause from a header has no received value too', () {
      final cause = Issue(const Required(), at: IssuePath.header / 'x', received: const Recorded('v'));
      final problem = Problem.toData(Issues.of(Issue(const NoVariantMatched(), causes: Issues.of(cause))));
      final issue = (problem['issues']! as List<Object?>).single! as Map<String, Object?>;
      expect((issue['causes']! as List<Object?>).single, isNot(contains('received')));
    });

    test('issueToData keeps the full value unless it is for the client', () {
      final issue = Issue(const Required(), at: IssuePath.header / 'x', received: Recorded('a' * 100));
      expect(Problem.issueToData(issue)['received'], 'a' * 100);
      expect(Problem.issueToData(issue, forClient: true), isNot(contains('received')));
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
      expect(
        Problem.issueToData(Issue(const Required(), received: const Redacted(length: 5))),
        isNot(contains('received')),
      );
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

final class _Throwing implements IssueMessages {
  const _Throwing();

  @override
  String message(Issue issue) => throw StateError('a wrong entry');

  @override
  String title(int status) => throw StateError('a wrong entry');
}
