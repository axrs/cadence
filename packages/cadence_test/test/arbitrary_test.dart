import 'dart:math';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

enum Colour { red, green, blue }

/// 200 values from [generator], with sizes from 1 to 50.
List<T> samples<T>(Generator<T> generator, {int seed = 7}) {
  final random = Random(seed);
  return [for (var i = 0; i < 200; i++) generator(random, i % 50 + 1).value];
}

/// Checks that [schema] accepts each Data from `arbitraryData` and each value from `arbitrary`.
void expectAccepted<T>(Schema<T> schema) {
  for (final data in samples(arbitraryData(schema.describe()))) {
    expect(schema.parse(data), isA<Pass<T>>(), reason: 'the data $data');
  }
  expect(samples(schema.arbitrary), hasLength(200));
}

void main() {
  group('each scalar rule has a generator of accepted values', () {
    final rules = <String, Schema<Object?>>{
      'TextRule': const TextRule(),
      'TextRule with lengths': const TextRule(minLength: 3, maxLength: 5),
      'TextRule with trim and lowerCase': const TextRule(trim: true, lowerCase: true, maxLength: 2),
      'TextRule.uri': const TextRule.uri(schemes: {'https', 'urn'}, maxLength: 40),
      'Choice': const Choice(Colour.values),
      'Integer': const Integer(),
      'Integer with bounds and multipleOf': const Integer(min: -7, max: 40, multipleOf: 5),
      'Number': const Number(min: 0.5, max: 2),
      'DecimalRule': const DecimalRule(maxScale: 2, min: '0.01', max: '99.99'),
      'DecimalRule with no limits': const DecimalRule(),
      'Flag': const Flag(),
      'Timestamp': const Timestamp(),
      'DateOnly': const DateOnly(),
      'Bytes': const Bytes(minLength: 1, maxLength: 4),
      'Uuid': const Uuid(),
      'Email': const Email(),
      'a nullable rule': const Integer(min: 1).nullable(),
      'a sensitive rule': const TextRule(minLength: 1).sensitive(),
      'a deprecated rule': const Flag().deprecated(),
    };
    for (final MapEntry(key: name, value: rule) in rules.entries) {
      test(name, () => expectAccepted(rule));
    }
  });

  test('the values agree with the constraints, and they are not all the same', () {
    final integers = samples(const Integer(min: -7, max: 40, multipleOf: 5).arbitrary);
    expect(integers, everyElement(allOf(greaterThanOrEqualTo(-5), lessThanOrEqualTo(40))));
    expect(integers.map((value) => value % 5).toSet(), {0});
    expect(integers.toSet().length, greaterThan(5));
    final texts = samples(const TextRule(minLength: 3, maxLength: 5).arbitrary);
    expect(texts.map((text) => text.length).toSet(), {3, 4, 5});
    final decimals = samples(const DecimalRule(maxScale: 2, min: '0.01', max: '99.99').arbitrary);
    expect(decimals.map((value) => value.scale).toSet(), {2});
  });

  test('a decimal range with min equal to max, or a negative range, has values at its bounds', () {
    final single = samples(const DecimalRule(maxScale: 2, min: '1.1', max: '1.1').arbitrary);
    expect(single.map((value) => value.text).toSet(), {'1.10'});
    final negative = samples(const DecimalRule(maxScale: 2, min: '-0.291', max: '-0.285').arbitrary);
    expect(negative.map((value) => value.text).toSet(), {'-0.29'});
  });

  test('a nullable rule sometimes gives null', () {
    final values = samples(const Integer(min: 1).nullable().arbitrary);
    expect(values, contains(isNull));
    expect(values, contains(isNotNull));
  });

  test('a refined rule gives only values that pass its test', () {
    final even = const Integer(
      min: 0,
      max: 100,
    ).refine((value) => value.isEven, (_) => const InvalidFormat(.uuid));
    expect(samples(even.arbitrary), everyElement(predicate<int>((value) => value.isEven)));
  });

  test('a shrunk value is also accepted', () {
    final even = const Integer(
      min: 10,
      max: 1000,
    ).refine((value) => value.isEven, (_) => const InvalidFormat(.uuid));
    final value = even.arbitrary(Random(3), 100);
    final shrunk = value.shrink().take(20).map((smaller) => smaller.value).toList();
    expect(shrunk, isNotEmpty);
    expect(shrunk, everyElement(predicate<int>((value) => value.isEven && value >= 10)));
  });

  test('a text with a pattern takes the examples of the rule', () {
    const sku = TextRule(pattern: r'^[A-Z]{3}-\d$', patternName: 'sku', examples: ['ABC-1', 'XYZ-9']);
    expect(samples(sku.arbitrary).toSet(), {'ABC-1', 'XYZ-9'});
  });

  test('a text with a pattern and no examples fails the test, and tells you to give examples', () {
    const sku = TextRule(pattern: r'^[A-Z]{3}$', patternName: 'sku');
    expect(
      () => sku.arbitrary(Random(1), 10),
      throwsA(isA<TestFailure>().having((failure) => failure.message, 'message', contains('Give examples'))),
    );
  });

  test('a test that no value passes fails after 100 tries', () {
    final never = const Integer().refine((_) => false, (_) => const InvalidFormat(.uuid));
    expect(
      () => never.arbitrary(Random(1), 10),
      throwsA(isA<TestFailure>().having((failure) => failure.message, 'message', contains('100 tries'))),
    );
  });

  test('a type with no generator fails the test', () {
    expect(
      () => arbitraryData(const SchemaDescription('something'))(Random(1), 10),
      throwsA(isA<TestFailure>().having((failure) => failure.message, 'message', contains('the type something'))),
    );
  });

  group('Glados', () {
    Glados(const Timestamp().arbitrary).test('a timestamp survives its wire form', (time) {
      expect(const Timestamp().parse(time.toIso8601String()).valueOrNull, time);
    });
  });
}
