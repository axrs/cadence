import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

void main() {
  test('a personal field parses as its rule, and its description has personal: true', () {
    const rule = PersonalField(TextRule(minLength: 1));
    expect(rule.parse('usr_1').valueOrNull, 'usr_1');
    expect(rule.parse('').issuesOrNull!.single.code, 'cadence.too_small');
    expect(rule.describe().type, 'string');
    expect(rule.describe().constraints, {'minLength': 1, 'personal': true});
    expect(const TextRule().personal().describe().constraints['personal'], isTrue);
  });
}
