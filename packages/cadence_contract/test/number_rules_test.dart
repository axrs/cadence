import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/rule_matchers.dart';

const fromText = ParseContext(coercion: .fromText);

List<String> codes(Checked<Object?> result) => [for (final issue in result.issuesOrNull!) issue.code];

DataDecimal decimal(String text) => DataDecimal.parse(text).valueOrNull!;

void main() {
  group('Integer', () {
    const quantity = Integer(min: 1, max: 99);

    test('gives the integer', () {
      expect(quantity.parse(5).valueOrNull, 5);
      expect(const Integer().parse(BigInt.from(-maxSafeInteger)).valueOrNull, -maxSafeInteger);
    });

    test('accepts a whole double, because a decoder can give one', () {
      expect(quantity.parse(5.0).valueOrNull, 5);
    });

    test('a fraction or a text is a TypeMismatch under strict coercion', () {
      expect(quantity.parse(1.5).issuesOrNull!.single.params, {'expected': 'integer', 'received': 'number'});
      expect(quantity.parse('5').issuesOrNull!.single.params, {'expected': 'integer', 'received': 'string'});
    });

    test('refuses a text of more than 1,000 characters before the parse, fast', () {
      final watch = Stopwatch()..start();
      final long = quantity.parse('1' * 1000000, context: fromText);
      expect(codes(long), ['cadence.too_large']);
      expect(watch.elapsedMilliseconds, lessThan(100));
    });

    test('reads a text of digits under fromText', () {
      expect(quantity.parse('+42', context: fromText).valueOrNull, 42);
    });

    test('-0 under fromText is zero, so it is out of the range', () {
      expect(quantity.parse('-0', context: fromText).valueOrNull, isNull);
    });

    for (final text in ['4.0', ' 4', '0x10', '']) {
      test('"$text" is not a text of digits, so it is a TypeMismatch under fromText', () {
        expect(codes(quantity.parse(text, context: fromText)), ['cadence.type_mismatch']);
      });
    }

    test('a value out of the range is a TooSmall or a TooLarge issue', () {
      expect(
        quantity.parse(0).issuesOrNull!.single.kind,
        sameKind(const TooSmall(Bound(measure: .value, limit: 1))),
      );
      final issue = quantity.parse(100).issuesOrNull!.single;
      expect(issue.kind, sameKind(const TooLarge(Bound(measure: .value, limit: 99))));
      expect(issue.received, recorded(100));
    });

    test('a number out of the safe range is TooLarge or TooSmall, also without a limit', () {
      final big = BigInt.two.pow(64);
      expect(const Integer().parse(big).issuesOrNull!.single.params['limit'], maxSafeInteger);
      expect(codes(const Integer().parse(-big)), ['cadence.too_small']);
      expect(codes(const Integer().parse('${maxSafeInteger + 1}', context: fromText)), ['cadence.too_large']);
    });

    test('collects the range issue and the step issue', () {
      const even = Integer(max: 10, multipleOf: 2);
      expect(codes(even.parse(11)), ['cadence.too_large', 'cadence.not_multiple_of']);
    });

    test('a value that is not a multiple names the step', () {
      const even = Integer(max: 10, multipleOf: 2);
      expect(even.parse(-3).issuesOrNull!.single.params, {'step': 2});
    });

    test('accepts a multiple of the step in the range', () {
      expect(const Integer(max: 10, multipleOf: 2).parse(8).valueOrNull, 8);
    });

    test('the pointer of an issue is the field of the rule', () {
      final issues = quantity.parse(0).issuesOrNull!.prefixed(const FieldKey('quantity')).under(.query);
      expect(issues.single.pointer, '/query/quantity');
    });

    test('describes its constraints', () {
      expect(const Integer(min: 0, multipleOf: 5).describe().toData(), {
        'type': 'integer',
        'constraints': {'minimum': 0, 'multipleOf': 5},
      });
    });
  });

  group('Number', () {
    const ratio = Number(min: 0, max: 1);

    test('gives a double from an integer or a double', () {
      expect(ratio.parse(1).valueOrNull, 1.0);
      expect(ratio.parse(0.25).valueOrNull, 0.25);
      expect(const Number().parse(BigInt.two.pow(70)).valueOrNull, 1180591620717411303424.0);
    });

    for (final value in [double.nan, double.infinity, double.negativeInfinity]) {
      test('$value is not finite, so it is a TypeMismatch', () {
        expect(codes(const Number().parse(value)), ['cadence.type_mismatch']);
      });
    }

    for (final (text, value) in [('-2.5e1', -25.0), ('.5', 0.5)]) {
      test('reads the text $text under fromText', () {
        expect(const Number().parse(text, context: fromText).valueOrNull, value);
      });
    }

    for (final text in ['NaN', 'Infinity', '1,5', '', ' 1']) {
      test('"$text" is not a number, so it is a TypeMismatch under fromText', () {
        expect(codes(const Number().parse(text, context: fromText)), ['cadence.type_mismatch']);
      });
    }

    test('a text is a TypeMismatch without fromText', () {
      expect(codes(const Number().parse('2.5')), ['cadence.type_mismatch']);
    });

    test('a value out of the range is a TooSmall or a TooLarge issue', () {
      expect(ratio.parse(-0.1).issuesOrNull!.single.params, {'measure': 'value', 'limit': 0.0, 'inclusive': true});
      expect(codes(ratio.parse(1.5)), ['cadence.too_large']);
    });

    test('describes its constraints', () {
      expect(ratio.describe().toData(), {
        'type': 'number',
        'constraints': {'minimum': 0.0, 'maximum': 1.0},
      });
    });
  });

  group('DecimalRule', () {
    const money = DecimalRule(maxScale: 2, min: '0.01', max: '1000');

    test('gives the decimal and keeps its scale', () {
      expect(money.parse('19.90').valueOrNull, decimal('19.90'));
      expect(money.parse('19.90').valueOrNull, isNot(decimal('19.9')));
      expect(money.parse(decimal('5.5')).valueOrNull, decimal('5.5'));
    });

    test('accepts an integer', () {
      expect(money.parse(7).valueOrNull, decimal('7'));
      expect(const DecimalRule().parse(BigInt.two.pow(80)).valueOrNull!.text, '1208925819614629174706176');
    });

    test('a double is a TypeMismatch, because a binary fraction is not exact', () {
      expect(money.parse(19.95).issuesOrNull!.single.params, {'expected': 'string', 'received': 'number'});
      expect(codes(money.parse(true)), ['cadence.type_mismatch']);
    });

    for (final text in ['1e3', '1.', '.5', '', '1,5']) {
      test('"$text" is not a decimal, so it is an InvalidFormat', () {
        expect(money.parse(text).issuesOrNull!.single.kind, sameKind(const InvalidFormat(.decimal)));
      });
    }

    test('compares the limits by value, not by scale', () {
      expect(money.parse('1000.00').valueOrNull, decimal('1000.00'));
      expect(
        money.parse('0.010').issuesOrNull!.single.kind,
        sameKind(const TooLarge(Bound(measure: .scale, limit: 2))),
      );
    });

    test('collects the scale issue and the range issue', () {
      final issues = money.parse('1000.001').issuesOrNull!;
      expect(issues.map((i) => i.code), ['cadence.too_large', 'cadence.too_large']);
      expect(issues.map((i) => i.params['measure']), ['scale', 'value']);
    });

    test('a value under the minimum names the decimal limit', () {
      expect(money.parse('0').issuesOrNull!.single.params, {'measure': 'value', 'limit': 0.01, 'inclusive': true});
    });

    test('a limit that is not a decimal text is an Unexpected issue, not an exception', () {
      expect(const DecimalRule(min: 'ten').parse('1').issuesOrNull!.single.kind, isA<Unexpected>());
    });

    test('the pointer of an issue is the field of the rule', () {
      final issues = money.parse('0').issuesOrNull!.prefixed(const FieldKey('amount')).under(.body);
      expect(issues.single.pointer, '/body/amount');
    });

    test('describes its constraints', () {
      expect(money.describe().toData(), {
        'type': 'decimal',
        'constraints': {'maxScale': 2, 'minimum': '0.01', 'maximum': '1000'},
      });
    });
  });

  test('the rules can be const', () {
    const rules = [TextRule(), TextRule.uri(), Integer(), Number(), DecimalRule()];
    expect(rules, hasLength(5));
  });
}
