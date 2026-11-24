import 'package:cadence_aws/src/dynamo_attributes.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

void main() {
  const item = <String, Object?>{
    'name': {'S': 'a'},
    'count': {'N': '7'},
  };

  group('the values that a store writes', () {
    test('a text is an S value', () {
      expect(textValue('a'), {'S': 'a'});
    });

    test('a number is an N value with the number as text', () {
      expect(numberValue(7), {'N': '7'});
    });

    test('a time is an N value in milliseconds since the epoch', () {
      expect(millisValue(DateTime.utc(1970, 1, 1, 0, 0, 1)), {'N': '1000'});
    });
  });

  group('the values that a store reads', () {
    test('textOf gives the text of an S attribute', () {
      expect(textOf(item, 'name'), 'a');
    });

    test('textOf gives null for an attribute that is not there', () {
      expect(textOf(item, 'other'), isNull);
    });

    test('intOf gives the number of an N attribute', () {
      expect(intOf(item, 'count'), 7);
    });

    test('intOf gives 0 for an attribute that is not there', () {
      expect(intOf(item, 'other'), 0);
    });

    test('attributeOf gives the value of the attribute with the type', () {
      expect(attributeOf(item, 'count', 'N'), '7');
    });
  });

  group('isConditionFailed', () {
    test('is true for a failed condition', () {
      expect(isConditionFailed(Issues.single(const Conflict(reason: 'condition_failed'))), isTrue);
    });

    test('is false for another conflict', () {
      expect(isConditionFailed(Issues.single(const Conflict(reason: 'other'))), isFalse);
    });
  });
}
