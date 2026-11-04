import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// A change to the price of a product: an amount and its currency, together.
final class TogetherTest {
  const TogetherTest(this.amount, this.currency);

  /// The rule of the price. The amount and the currency are a group.
  static const price = ObjectRule<TogetherTest>(_read);

  /// A product with a nested price, to show the path of an issue in a nested object.
  static const product = ObjectRule<TogetherTest>(_product);

  final Patch<int> amount;
  final Patch<String> currency;

  @override
  String toString() => 'TogetherTest($amount, $currency)';
}

Checked<TogetherTest> _read(ObjectReader f) {
  final amount = f.patch('amount', const Integer(min: 0), clearable: true);
  final currency = f.patch(
    'currency',
    const TextRule(pattern: r'^[A-Z]{3}$', patternName: 'currency'),
    clearable: true,
  );
  f.together(const ['amount', 'currency']);
  return f.build(() => TogetherTest(amount.value, currency.value));
}

Checked<TogetherTest> _product(ObjectReader f) {
  final price = f.required('price', TogetherTest.price);
  return f.build(() => price.value);
}

/// The code, the pointer and the params of each issue of [result].
List<String> issuesOf(Checked<Object?> result) => [
  for (final issue in result.issuesOrNull ?? const <Issue>[]) '${issue.code} ${issue.at.pointer} ${issue.kind.params}',
];

void main() {
  test('all keys, all keys with null, or no key make a complete group', () {
    for (final data in [
      {'amount': 100, 'currency': 'EUR'},
      {'amount': null, 'currency': null},
      <String, Object?>{},
    ]) {
      expect(TogetherTest.price.parse(data), isA<Pass<TogetherTest>>(), reason: '$data');
    }
  });

  test('a missing key gives one Inconsistent at the key, with each key of the group', () {
    expect(issuesOf(TogetherTest.price.parse({'amount': 100})), [
      'cadence.inconsistent /currency {fields: [amount, currency], rule: together}',
    ]);
    expect(issuesOf(TogetherTest.price.parse({'currency': 'EUR'})), [
      'cadence.inconsistent /amount {fields: [amount, currency], rule: together}',
    ]);
  });

  test('a key with null next to a key with a value is not complete', () {
    expect(issuesOf(TogetherTest.price.parse({'amount': 100, 'currency': null})), [
      'cadence.inconsistent /currency {fields: [amount, currency], rule: together}',
    ]);
  });

  test('the issues of the fields and of the group come together, and a nested group has the full path', () {
    expect(
      issuesOf(
        TogetherTest.product.parse({
          'price': {'amount': -1},
        }),
      ),
      [
        'cadence.too_small /price/amount {measure: value, limit: 0, inclusive: true}',
        'cadence.inconsistent /price/currency {fields: [amount, currency], rule: together}',
      ],
    );
  });

  test('the description of the object has the groups', () {
    expect(TogetherTest.price.describe().constraints['together'], [
      ['amount', 'currency'],
    ]);
  });
}
