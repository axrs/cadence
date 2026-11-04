import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

const title = DeprecatedField(TextRule(maxLength: 5), since: '2026-12', sunset: '2027-06-01');

final class Product {
  const Product(this.name, this.title);
  final String name;
  final String? title;
}

Checked<Product> readProduct(ObjectReader f) {
  final name = f.required('name', const TextRule());
  final old = f.optional('title', title);
  return f.build(() => Product(name.value, old.value));
}

void main() {
  test('parses like the inner rule, with the same issues', () {
    expect(title.parse('Lamp').valueOrNull, 'Lamp');
    expect(title.parse('Lamp shade').issuesOrNull!.map((issue) => issue.code), ['cadence.too_large']);
    expect(title.parse(7).issuesOrNull!.map((issue) => issue.code), ['cadence.type_mismatch']);
  });

  test('describes the inner rule with the deprecation and its dates', () {
    expect(title.describe().toData(), {
      'type': 'string',
      'constraints': {'maxLength': 5, 'deprecated': true, 'deprecatedSince': '2026-12', 'sunset': '2027-06-01'},
    });
  });

  test('leaves out the dates that it does not have', () {
    expect(const DeprecatedField(Integer()).describe().constraints, {'deprecated': true});
    expect(const DeprecatedField(Integer(), sunset: '2027-06-01').describe().constraints, {
      'deprecated': true,
      'sunset': '2027-06-01',
    });
  });

  test('a deprecated field of an object shows in the description of the object', () {
    const rule = ObjectRule(readProduct);
    final children = rule.describe().children;
    expect(children['title']!.constraints, containsPair('deprecated', true));
    expect(children['title']!.constraints, containsPair('sunset', '2027-06-01'));
    expect(children['name']!.constraints, isNot(contains('deprecated')));
    expect(rule.parse({'name': 'Lamp', 'title': 'Old'}).valueOrNull?.title, 'Old');
  });

  test('deprecated() gives the same rule', () {
    const rule = TextRule(maxLength: 5);
    final deprecated = rule.deprecated(since: '2026-12', sunset: '2027-06-01');
    expect(deprecated.schema, same(rule));
    expect(deprecated.describe(), title.describe());
  });

  test('a deprecated field can also be sensitive', () {
    const secret = SensitiveField(DeprecatedField(TextRule(maxLength: 2), since: '2026-12'));
    expect(secret.describe().constraints, {
      'maxLength': 2,
      'deprecated': true,
      'deprecatedSince': '2026-12',
      'sensitive': true,
    });
    expect(secret.parse('abc').issuesOrNull!.single.received, isA<Redacted>());
  });
}
