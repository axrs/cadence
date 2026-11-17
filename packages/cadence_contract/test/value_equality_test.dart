import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

void main() {
  test('a list is equal to a list with equal items in the same sequence', () {
    expect(ValueEquality.equals([1, 2], [1, 2]), isTrue);
    expect(ValueEquality.equals([1, 2], [2, 1]), isFalse);
    expect(ValueEquality.hash([1, 2]), ValueEquality.hash([1, 2]));
  });

  test('a set is equal to a set with equal items in any sequence', () {
    expect(ValueEquality.equals({1, 2}, {2, 1}), isTrue);
    expect(ValueEquality.equals({1, 2}, {1, 3}), isFalse);
    expect(ValueEquality.hash({1, 2}), ValueEquality.hash({2, 1}));
  });

  test('set equality matches the items one to one, in the two directions', () {
    final a = {
      [1],
      [1],
    };
    final b = {
      [1],
      [2],
    };
    expect((ValueEquality.equals(a, b), ValueEquality.equals(b, a)), (false, false));
  });

  test('a map is equal to a map with the same keys and equal values, at each depth', () {
    expect(
      ValueEquality.equals(
        {
          'a': [1],
          'b': {2},
        },
        {
          'b': {2},
          'a': [1],
        },
      ),
      isTrue,
    );
    expect(ValueEquality.equals({'a': 1}, {'a': 2}), isFalse);
    expect(ValueEquality.equals({'a': 1}, {'b': 1}), isFalse);
  });

  test('a list is not equal to a set, and other values use ==', () {
    expect(ValueEquality.equals([1], {1}), isFalse);
    expect(ValueEquality.equals('a', 'a'), isTrue);
    expect(ValueEquality.equals(null, null), isTrue);
    expect(ValueEquality.hash('a'), 'a'.hashCode);
  });
}
