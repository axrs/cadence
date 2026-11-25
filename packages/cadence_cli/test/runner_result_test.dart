import 'package:cadence_cli/src/runner_result.dart';
import 'package:test/test.dart';

void main() {
  group('textsOf', () {
    test('gives each item of a list as a text', () {
      expect(textsOf(['a', 2, null]), ['a', '2', '']);
    });

    test('gives an empty list for a value that is not a list', () {
      expect(textsOf({'a': 1}), isEmpty);
    });
  });
}
