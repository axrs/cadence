import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

void main() {
  test('Described parses like its rule, and gives the description', () {
    const rule = Described(TextRule(maxLength: 3), 'The code.');
    expect(rule.parse('abc').valueOrNull, 'abc');
    expect(rule.parse('abcd').issuesOrNull!.single.kind, isA<TooLarge>());
    final description = rule.describe();
    expect(description.description, 'The code.');
    expect(description.constraints, const TextRule(maxLength: 3).describe().constraints);
  });

  test('the examples of Described replace the examples of the rule only if they are not empty', () {
    const rule = TextRule(examples: ['a']);
    expect(const Described(rule, 'd').describe().examples, ['a']);
    expect(const Described(rule, 'd', examples: ['b']).describe().examples, ['b']);
  });

  test('described() is the same as Described', () {
    expect(
      const TextRule().described('d').describe().toData(),
      const Described(TextRule(), 'd').describe().toData(),
    );
  });
}
