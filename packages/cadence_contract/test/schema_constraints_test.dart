import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

void main() {
  group('SchemaConstraints', () {
    test('gives the typed value of each rule', () {
      const description = SchemaDescription(
        'string',
        constraints: {
          'minLength': 1,
          'maxLength': 20,
          'pattern': '^[a-z]+\$',
          'nullable': true,
          'required': ['id', 'name'],
          'together': [
            ['from', 'to'],
          ],
          'enum': ['a', 'b'],
          'default': null,
        },
      );
      final rules = description.rules;
      expect(rules.minLength, 1);
      expect(rules.maxLength, 20);
      expect(rules.pattern, r'^[a-z]+$');
      expect(rules.nullable, isTrue);
      expect(rules.required, ['id', 'name']);
      expect(rules.together, [
        ['from', 'to'],
      ]);
      expect(rules.choices, ['a', 'b']);
      expect(rules.hasDefault, isTrue);
      expect(rules.defaultValue, isNull);
    });

    test('gives null, false or an empty list for a rule that is not there', () {
      final rules = const SchemaDescription('string').rules;
      expect(rules.maxLength, isNull);
      expect(rules.minimum, isNull);
      expect(rules.strict, isNull);
      expect(rules.unique, isFalse);
      expect(rules.required, isEmpty);
      expect(rules.together, isEmpty);
      expect(rules.choices, isNull);
      expect(rules.hasDefault, isFalse);
    });

    test('tells a number from the text of a decimal', () {
      const integer = SchemaDescription('integer', constraints: {'minimum': 0, 'maximum': 9});
      const decimal = SchemaDescription('decimal', constraints: {'minimum': '0.5', 'maximum': '9.5'});
      expect((integer.rules.minimum, integer.rules.maximum), (0, 9));
      expect(integer.rules.decimalMinimum, isNull);
      expect((decimal.rules.decimalMinimum, decimal.rules.decimalMaximum), ('0.5', '9.5'));
      expect(decimal.rules.minimum, isNull);
    });

    test('gives null for a rule with a different type', () {
      const description = SchemaDescription('string', constraints: {'maxLength': 'long', 'strict': 'yes'});
      expect(description.rules.maxLength, isNull);
      expect(description.rules.strict, isNull);
    });

    test('is a view of the map of the constraints', () {
      const description = SchemaDescription('object', constraints: {'strict': false});
      expect(description.rules['strict'], isFalse);
      expect(description.rules.strict, isFalse);
      expect(Map.of(description.rules), description.constraints);
    });
  });
}
