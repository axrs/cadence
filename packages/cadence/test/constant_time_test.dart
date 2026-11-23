import 'package:cadence/cadence.dart';
import 'package:test/test.dart';

void main() {
  test('the same bytes are equal', () {
    expect(constantTimeEquals([1, 2, 3], [1, 2, 3]), isTrue);
  });

  test('two empty lists are equal', () {
    expect(constantTimeEquals([], []), isTrue);
  });

  test('a different byte makes the lists differ', () {
    expect(constantTimeEquals([1, 2, 3], [1, 2, 4]), isFalse);
  });

  test('a longer second list differs', () {
    expect(constantTimeEquals([1, 2], [1, 2, 0]), isFalse);
  });

  test('a shorter second list differs', () {
    expect(constantTimeEquals([1, 2, 0], [1, 2]), isFalse);
  });

  test('an empty list differs from a list of zeros', () {
    expect(constantTimeEquals([], [0]), isFalse);
  });
}
