/// Checks that each example of the guide to the problem format is a golden response of the showcase.
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// The guide, from the root of this package.
const guidePath = '../../../documentation/guides/problem-details.md';

/// The golden responses of the scenarios, from the root of this package.
const goldenPath = 'test/golden/scenarios.json';

void main() {
  final guide = File(guidePath).readAsStringSync().replaceAll('\r\n', '\n');
  final goldens = (jsonDecode(File(goldenPath).readAsStringSync()) as Map).cast<String, Object?>();
  final examples = RegExp(r'<!-- golden: (.+?) -->\n```json\n(.*?)\n```', dotAll: true).allMatches(guide).toList();

  test('the guide has examples', () => expect(examples, hasLength(greaterThanOrEqualTo(10))));

  for (final example in examples) {
    final scenario = example[1]!;
    test('the example "$scenario" is the body of its golden response', () {
      final steps = goldens[scenario];
      expect(steps, isA<List<Object?>>(), reason: 'the showcase has no scenario "$scenario"');
      final failed = [
        for (final step in (steps! as List).cast<Map<String, Object?>>())
          if ((step['status']! as int) >= 400) step,
      ];
      expect(failed, isNotEmpty, reason: 'the scenario "$scenario" has no error response');
      expect(jsonDecode(example[2]!), failed.first['body']);
    });
  }
}
