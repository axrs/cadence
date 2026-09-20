import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/products_app.dart';

/// The message of the failure when [item] does not match [matcher].
String mismatch(Object? item, Matcher matcher) {
  try {
    expect(item, matcher);
  } on TestFailure catch (failure) {
    return failure.message ?? '';
  }
  fail('$item matches $matcher');
}

void main() {
  late MkResponse found;
  late MkResponse missing;
  late MkResponse invalid;

  setUpAll(() async {
    found = await send(MkRequest.get('/products/prd_1'));
    missing = await send(MkRequest.get('/products/prd_404'));
    invalid = await send(MkRequest.get('/products/nope?limit=99'));
  });

  final tooLarge = Issue(
    const TooLarge(Bound(measure: Measure.value, limit: 10)),
    at: const IssuePath.from(IssueSource.query) / 'limit',
  );

  group('hasIssue', () {
    test('matches the fields of an Issue', () {
      expect(tooLarge, hasIssue(code: 'cadence.too_large', pointer: '/query/limit'));
      expect(tooLarge, hasIssue(kind: isA<TooLarge>(), source: IssueSource.query));
      expect(tooLarge, hasIssue(source: 'query', params: containsPair('limit', 10)));
      expect(tooLarge, isNot(hasIssue(code: 'cadence.too_large', pointer: '/query/page')));
    });

    test('matches one issue of Issues or of an MkResponse', () {
      expect(invalid.issues, hasIssue(code: 'cadence.too_large'));
      expect(invalid, hasIssue(pointer: '/path/id'));
      expect(missing, hasIssue(kind: isA<NotFound>()));
      expect(found, isNot(hasIssue()));
    });

    test('matches the Data of an issue in a problem body', () {
      final data = Problem.issueToData(tooLarge, forClient: true);
      expect(data, hasIssue(code: 'cadence.too_large', source: IssueSource.query, pointer: '/query/limit'));
      expect(data, isNot(hasIssue(kind: isA<TooLarge>())));
    });

    test('the message names the field that does not match', () {
      expect(mismatch(tooLarge, hasIssue(pointer: '/query/page')), contains("has pointer '/query/limit'"));
      expect(
        mismatch(Problem.issueToData(tooLarge), hasIssue(kind: anything)),
        contains('has no kind, because it is the Data of an issue'),
      );
    });

    test('the message lists the issues if no issue matches', () {
      final message = mismatch(invalid, hasIssue(code: 'cadence.not_found'));
      expect(message, contains("an issue with code 'cadence.not_found'"));
      expect(message, contains('[cadence.invalid_format at /path/id, cadence.too_large at /query/limit]'));
      expect(mismatch(found, hasIssue()), contains('has no issues, because its status is 200'));
    });
  });

  group('hasOnlyIssues', () {
    test('matches each issue one time, in any order', () {
      final matcher = hasOnlyIssues([hasIssue(pointer: '/query/limit'), hasIssue(code: 'cadence.invalid_format')]);
      expect(invalid, matcher);
      expect(invalid.issues, matcher);
    });

    test('an issue that is not in the list does not match', () {
      final message = mismatch(invalid, hasOnlyIssues([hasIssue(code: 'cadence.invalid_format')]));
      expect(
        message,
        contains('has the issues [cadence.invalid_format at /path/id, cadence.too_large at /query/limit]'),
      );
    });

    test('a response with no issues does not match', () {
      expect(mismatch(found, hasOnlyIssues([])), contains('has no issues, because its status is 200'));
    });
  });

  group('hasProblem', () {
    test('matches a problem body, its status and its issues as Data', () {
      expect(missing, hasProblem());
      expect(missing, hasProblem(status: 404, issues: contains(hasIssue(code: 'cadence.not_found'))));
      expect(invalid, hasProblem(issues: hasLength(2)));
    });

    test('a response that is not a problem does not match', () {
      expect(mismatch(found, hasProblem()), contains('has the content type application/json, not a problem type'));
    });

    test('the message shows the status and the issues of the problem', () {
      final message = mismatch(missing, hasProblem(status: 400));
      expect(message, contains('has a problem with status 404 and the issues [cadence.not_found'));
    });
  });

  group('isPass and isFail', () {
    test('isPass matches a Pass and its value', () {
      expect(const Pass(3), isPass());
      expect(const Pass(3), isPass(greaterThan(2)));
      expect(found.as(Product.contract), isPass(isA<Product>().having((p) => p.name, 'name', 'Lamp')));
      expect(Fail<int>(Issues.single(const Required())), isNot(isPass()));
    });

    test('isFail matches a Fail and its issues', () {
      final failed = Fail<int>(Issues.of(tooLarge));
      expect(failed, isFail());
      expect(failed, isFail(hasIssue(pointer: '/query/limit')));
      expect(failed, isFail(hasOnlyIssues([hasIssue(code: 'cadence.too_large')])));
      expect(const Pass(3), isNot(isFail()));
    });

    test('the message shows the other result', () {
      expect(mismatch(Fail<int>(Issues.of(tooLarge)), isPass()), contains('is a Fail with the issues'));
      expect(mismatch(const Pass(3), isFail()), contains('is a Pass with the value <3>'));
      expect(mismatch(3, isPass()), contains('is not a Checked'));
      expect(
        mismatch(Fail<int>(Issues.of(tooLarge)), isFail(hasIssue(code: 'cadence.required'))),
        contains('has the issues [cadence.too_large at /query/limit]'),
      );
    });
  });
}
