import 'dart:math';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// A change to a product, as a JSON merge patch. The amount and the currency come together.
final class PatchSamplesTest {
  const PatchSamplesTest(this.name, this.note, this.amount, this.currency);

  /// The contract of the change.
  static const contract = Contract<PatchSamplesTest>(name: 'ProductPatch', schema: ObjectRule(_read), toData: _write);

  final Patch<String> name;
  final Patch<String> note;
  final Patch<int> amount;
  final Patch<String> currency;
}

Checked<PatchSamplesTest> _read(ObjectReader f) {
  final name = f.patch('name', const TextRule(minLength: 1, maxLength: 8));
  final note = f.patch('note', const TextRule(maxLength: 20), clearable: true);
  final amount = f.patch('amount', const Integer(min: 0), clearable: true);
  final currency = f.patch('currency', const TextRule(minLength: 3, maxLength: 3), clearable: true);
  f.together(const ['amount', 'currency']);
  return f.build(() => PatchSamplesTest(name.value, note.value, amount.value, currency.value));
}

Map<String, Object?> _write(PatchSamplesTest value) => {
  ...value.name.entry('name'),
  ...value.note.entry('note'),
  ...value.amount.entry('amount'),
  ...value.currency.entry('currency'),
};

/// The state of [key] in [data]: `absent`, `cleared` or `set`.
String stateOf(Map<String, Object?> data, String key) => switch (data.containsKey(key)) {
  false => 'absent',
  true when data[key] == null => 'cleared',
  true => 'set',
};

void main() {
  final description = PatchSamplesTest.contract.describe();
  final samples = List.generate(
    300,
    (seed) => arbitraryData(description)(Random(seed), 10).value! as Map<String, Object?>,
  );

  for (final (field, states) in [
    ('note', {'absent', 'cleared', 'set'}),
    ('amount', {'absent', 'cleared', 'set'}),
    ('name', {'absent', 'set'}),
  ]) {
    test('the samples give the field $field as ${states.join(', ')}', () {
      expect(samples.map((data) => stateOf(data, field)).toSet(), states);
    });
  }

  test('each sample keeps the group whole: both keys or none, and both null or both with values', () {
    expect(samples.where((data) => stateOf(data, 'amount') != stateOf(data, 'currency')), isEmpty);
  });

  test('each sample parses', () {
    expect(samples.where((data) => PatchSamplesTest.contract.parse(data).isFail), isEmpty);
  });

  test('the wrong samples break the group', () {
    final inputs = List.generate(300, (seed) => PatchSamplesTest.contract.invalid(Random(seed), 10).value);
    expect(
      inputs.where((input) => input.kind.code == const Inconsistent([], '').code).map((input) => input.change),
      containsAll([
        'no amount of the group amount, currency',
        'no currency of the group amount, currency',
        'null for amount of the group amount, currency',
      ]),
    );
  });

  test('each wrong sample gives exactly its one issue', () {
    expectInvalidInputs(PatchSamplesTest.contract.schema, count: 300);
  });

  test('expectRulesAgree passes for a PATCH contract', () {
    expect(rulesAgreeProblems(PatchSamplesTest.contract, runs: 200), isEmpty);
  });
}
