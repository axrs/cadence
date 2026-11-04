import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// A line of an order, with the contracts of the tests.
final class ExpectRulesAgreeTest {
  const ExpectRulesAgreeTest(this.sku, this.quantity, this.note);

  /// A correct contract: `toData` gives the Data that the schema reads.
  static const line = Contract<ExpectRulesAgreeTest>(name: 'Line', schema: ObjectRule(_read), toData: _write);

  /// A contract whose `toData` forgets the required field `quantity`.
  static const forgets = Contract<ExpectRulesAgreeTest>(name: 'Line', schema: ObjectRule(_read), toData: _forget);

  /// A contract whose `toData` throws.
  static const throws = Contract<ExpectRulesAgreeTest>(name: 'Line', schema: ObjectRule(_read), toData: _throw);

  /// A contract whose `toData` adds 1 to the quantity, so a second round gives other Data.
  static const drifts = Contract<ExpectRulesAgreeTest>(name: 'Line', schema: ObjectRule(_read), toData: _drift);

  final String sku;
  final int quantity;
  final String? note;
}

Checked<ExpectRulesAgreeTest> _read(ObjectReader f) {
  final sku = f.required('sku', const TextRule(minLength: 1, maxLength: 8));
  final quantity = f.required('quantity', const Integer(min: 1));
  final note = f.optional('note', const TextRule(maxLength: 20));
  return f.build(() => ExpectRulesAgreeTest(sku.value, quantity.value, note.value));
}

Map<String, Object?> _write(ExpectRulesAgreeTest line) => {
  'sku': line.sku,
  'quantity': line.quantity,
  'note': ?line.note,
};

Map<String, Object?> _forget(ExpectRulesAgreeTest line) => {'sku': line.sku};

Map<String, Object?> _throw(ExpectRulesAgreeTest line) => throw StateError('no Data for ${line.sku}');

Map<String, Object?> _drift(ExpectRulesAgreeTest line) => {'sku': line.sku, 'quantity': line.quantity + 1};

Checked<String> _code(ObjectReader f) {
  final code = f.required('code', const TextRule(pattern: r'^[A-Z]{3}$', patternName: 'code'));
  return f.build(() => code.value);
}

/// A test failure whose message contains each of [parts].
Matcher failsWith(List<String> parts) =>
    throwsA(isA<TestFailure>().having((failure) => failure.message, 'message', stringContainsInOrder(parts)));

void main() {
  test('a contract whose rules agree with its samples passes', () {
    expectRulesAgree(ExpectRulesAgreeTest.line);
    expect(rulesAgreeProblems(ExpectRulesAgreeTest.line, seed: 9), isEmpty);
  });

  test('a toData that forgets a required field fails, with the seed and the issue of each sample', () {
    expect(
      () => expectRulesAgree(ExpectRulesAgreeTest.forgets, runs: 10, seed: 4),
      failsWith([
        'the rules of Line do not agree with 10 sample(s). The seed is 4.',
        'sample 0: toData gave Data that the schema refuses: cadence.required at "/quantity"',
        'sample 9:',
      ]),
    );
  });

  test('a toData that throws gives the error of each sample', () {
    expect(
      rulesAgreeProblems(ExpectRulesAgreeTest.throws, runs: 3).firstOrNull,
      startsWith('sample 0: toData failed: cadence.unexpected (Bad state: no Data for'),
    );
  });

  test('a toData that gives other Data on a second round fails', () {
    final problems = rulesAgreeProblems(ExpectRulesAgreeTest.drifts, runs: 5);
    expect(problems, hasLength(5));
    expect(problems.firstOrNull, startsWith('sample 0: a second round gave other Data:'));
  });

  test('a rule that the sampler does not know fails with its path, and tells you to give examples', () {
    const contract = Contract<String>(name: 'Code', schema: ObjectRule(_code), toData: _codeData);
    expect(() => expectRulesAgree(contract), failsWith(['no sample at "/code"', 'Give examples to the rule']));
  });

  test('wrong samples are part of the check', () {
    // A schema that accepts each value of a wrong type gives no issue for a wrong sample.
    final lax = Contract<Object?>(name: 'Lax', schema: const _Lax(), toData: (value) => value);
    expect(rulesAgreeProblems(lax, runs: 20), anyElement(contains('gave a Pass')));
  });
}

Map<String, Object?> _codeData(String code) => {'code': code};

/// A schema that says that it reads a text, but accepts each value.
final class _Lax extends Schema<Object?> {
  const _Lax();

  @override
  Checked<Object?> check(Object? data, ParseContext context) => Pass(data);

  @override
  SchemaDescription describe() => const TextRule().describe();
}
