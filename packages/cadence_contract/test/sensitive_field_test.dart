import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

const pin = SensitiveField(TextRule(minLength: 4, maxLength: 6, pattern: r'^\d+$', patternName: 'pin'));

void main() {
  group('SensitiveField', () {
    test('gives the value of the inner rule', () {
      expect(pin.parse('1234').valueOrNull, '1234');
    });

    test('keeps the codes, the params and the pointers, but not the received value', () {
      final issues = pin.parse('12a').issuesOrNull!.prefixed(const FieldKey('pin')).under(IssueSource.body);
      expect(issues.map((i) => i.code), ['cadence.too_small', 'cadence.invalid_format']);
      expect(issues.first.params, {'measure': 'length', 'limit': 4, 'inclusive': true});
      expect(issues.map((i) => i.pointer), ['/body/pin', '/body/pin']);
      for (final issue in issues) {
        expect(issue.received, isA<Redacted>().having((r) => r.length, 'length', 3));
      }
    });

    test('a value that is not a text is redacted without a length', () {
      expect(pin.parse(1234).issuesOrNull!.single.received, isA<Redacted>().having((r) => r.length, 'length', isNull));
    });

    test('a problem does not show the value', () {
      final problem = Problem.toData(pin.parse('12a').issuesOrNull!.under(IssueSource.body));
      final issues = problem['issues']! as List<Object?>;
      expect(issues, everyElement(isNot(contains('received'))));
      expect(Data.debug(problem), isNot(contains('12a')));
    });

    test('describes the inner rule as sensitive, without examples', () {
      const token = SensitiveField(TextRule(maxLength: 64, description: 'Card token', examples: ['tok_1']));
      expect(token.describe().toData(), {
        'type': 'string',
        'constraints': {'maxLength': 64, 'sensitive': true},
        'description': 'Card token',
      });
    });

    test('sensitive() gives the same rule', () {
      const rule = Integer(min: 1);
      expect(rule.sensitive().schema, same(rule));
      expect(rule.sensitive().parse(0).issuesOrNull!.single.received, isA<Redacted>());
      expect(rule.sensitive().describe(), const SensitiveField(rule).describe());
    });
  });

  group('Issue.redacted', () {
    test('redacts the causes too and keeps the other fields', () {
      final issue = Issue(
        const NoVariantMatched(),
        at: IssuePath.body / 'payment',
        hint: const Because('no variant'),
        severity: Severity.warning,
        received: const Recorded({'card': 'x'}),
        causes: Issues.single(const Required()),
      );
      final copy = Issues.of(issue, [Issue(const Required(), received: const Recorded('secret'))]).redacted();
      expect(copy.first.received, isA<Redacted>());
      expect(copy.first.pointer, '/body/payment');
      expect(copy.first.hint, same(issue.hint));
      expect(copy.first.severity, Severity.warning);
      expect(copy.first.causes!.single.received, isA<Unrecorded>());
      expect(copy.last.received, isA<Redacted>().having((r) => r.length, 'length', 6));
    });

    test('leaves a value that is not recorded as it is', () {
      expect(Issue(const Required(), received: const Redacted(2)).redacted().received, isA<Redacted>());
      expect(Issue(const Required()).redacted().received, isA<Unrecorded>());
    });
  });

  test('a sensitive rule can be const', () {
    const rules = [SensitiveField(Integer()), SensitiveField(Email())];
    expect(rules, hasLength(2));
  });
}
