import 'dart:convert';
import 'dart:math';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:glados/glados.dart' show ExploreConfig, Glados2, IntAnys, any;
import 'package:test/test.dart';

typedef Line = ({String sku, int quantity, String? note, bool gift});

Checked<Line> _line(ObjectReader f) {
  final sku = f.required('sku', const TextRule(minLength: 1, maxLength: 8));
  final quantity = f.required('quantity', const Integer(min: 1, max: 9));
  final note = f.optional('note', const TextRule(maxLength: 20));
  final gift = f.withDefault('gift', const Flag(), false);
  return f.build(() => (sku: sku.value, quantity: quantity.value, note: note.value, gift: gift.value));
}

Checked<int> _card(ObjectReader f) {
  final last4 = f.required('last4', const Integer(min: 0, max: 9999));
  return f.build(() => last4.value);
}

Checked<int> _invoice(ObjectReader f) {
  final days = f.required('days', const Integer(min: 7, max: 60));
  return f.build(() => -days.value);
}

/// The rules of the tests.
abstract final class SamplerTest {
  /// A line of an order, with optional fields and a default.
  static const line = ObjectRule(_line);

  /// A payment by card, which gives the last four digits, or by invoice, which gives the days as a negative number.
  static const payment = Union<int>('type', {'card': ObjectRule(_card), 'invoice': ObjectRule(_invoice)});
}

/// A colour, for a `Choice`.
enum Colour { red, green, blue }

/// A category with its child categories.
final class Category {
  const Category(this.name, this.children);

  final String name;
  final List<Category> children;

  /// The number of levels.
  int get depth => 1 + children.fold(0, (deepest, child) => max(deepest, child.depth));
}

Checked<Category> _category(ObjectReader f) {
  final name = f.required('name', const TextRule(minLength: 1, maxLength: 5));
  final children = f.withDefault('children', const Many(Lazy(category, name: 'Category', maxDepth: 6)), <Category>[]);
  return f.build(() => Category(name.value, children.value));
}

Schema<Category> category() => const ObjectRule(_category);

/// The issues of [checked] as `<code> <pointer>`.
List<String> issuesOf(Checked<Object?> checked) => [
  for (final issue in checked.issuesOrNull ?? const <Issue>[]) '${issue.code} ${issue.at.pointer}',
];

void main() {
  group('each rule gives values that it accepts', () {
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
      'an object': SamplerTest.line,
      'a list with uniqueBy': const Many(SamplerTest.line, minItems: 1, maxItems: 4, uniqueBy: 'sku'),
      'a unique list with few choices': const Many(Integer(min: 0, max: 9), maxItems: 10, unique: true),
      'a map': const MapOf(Integer(min: 0), maxKeys: 3),
      'a union': SamplerTest.payment,
    };
    for (final MapEntry(key: name, value: rule) in rules.entries) {
      // The sampler obeys each constraint, so each Data passes the parse at the first try.
      Glados2(any.int, any.intInRange(1, 51), ExploreConfig(numRuns: 200)).test('$name: each sample passes the parse', (
        seed,
        size,
      ) {
        final data = Sampler(Random(seed)).data(rule.describe(), size: size).valueOrNull;
        expect(rule.parse(data), isA<Pass<Object?>>(), reason: 'the data ${jsonEncode(data)}');
      });

      test('$name: samples gives the count', () {
        expect(rule.samples(count: 20).valueOrNull, hasLength(20));
      });
    }
  });

  test('the same seed gives the same values, and another seed gives other values', () {
    const rule = Integer(min: 0, max: 1000000);
    expect(rule.samples(seed: 3).valueOrNull, rule.samples(seed: 3).valueOrNull);
    expect(rule.samples(seed: 3).valueOrNull, isNot(rule.samples(seed: 4).valueOrNull));
  });

  test('the integers agree with the range and the step, and they are not all the same', () {
    final integers = const Integer(min: -7, max: 40, multipleOf: 5).samples(count: 200).valueOrNull!;
    expect(integers, everyElement(inInclusiveRange(-5, 40)));
    expect(integers.map((value) => value % 5).toSet(), {0});
    expect(integers.toSet().length, greaterThan(5));
  });

  test('the texts have each permitted length', () {
    final texts = const TextRule(minLength: 3, maxLength: 5).samples(count: 200).valueOrNull!;
    expect(texts.map((text) => text.length).toSet(), {3, 4, 5});
  });

  test('the objects have optional fields with and without a value', () {
    final lines = SamplerTest.line.samples(count: 200).valueOrNull!;
    expect(lines.map((value) => value.note), containsAll([isNull, isNotNull]));
    expect(lines.map((value) => value.gift).toSet(), {true, false});
  });

  test('the unions give each variant', () {
    final payments = SamplerTest.payment.samples(count: 200).valueOrNull!;
    expect(payments.map((value) => value.isNegative).toSet(), {true, false});
  });

  test('a nullable rule gives null and other values', () {
    expect(const Integer(min: 1).nullable().samples(count: 200).valueOrNull, containsAll([isNull, isNotNull]));
  });

  test('the size limits a text and bytes, also when the rule has a larger maxLength', () {
    final texts = const TextRule(maxLength: 5000).samples(count: 50).valueOrNull!;
    expect(texts.map((text) => text.length), everyElement(lessThanOrEqualTo(10)));
    final bytes = const Bytes(maxLength: 5000).samples(count: 50).valueOrNull!;
    expect(bytes.map((value) => value.length), everyElement(lessThanOrEqualTo(10)));
  });

  test('a refined rule gives only values that pass its test', () {
    final even = const Integer(min: 0, max: 100).refine((value) => value.isEven, (_) => const InvalidFormat(.uuid));
    expect(even.samples(count: 100).valueOrNull, everyElement(predicate<int>((value) => value.isEven)));
  });

  test('a text with a pattern takes the examples of the rule', () {
    const sku = TextRule(pattern: r'^[A-Z]{3}-\d$', patternName: 'sku', examples: ['ABC-1', 'XYZ-9']);
    expect(sku.samples(count: 50).valueOrNull!.toSet(), {'ABC-1', 'XYZ-9'});
  });

  test('a recursive contract stops, and gives more than one level', () {
    final contract = Contract<Category>(name: 'Category', schema: category(), toData: (_) => null);
    final depths = contract.samples(count: 200).valueOrNull!.map((value) => value.depth);
    expect(depths.reduce(max), greaterThan(1));
    expect(depths, everyElement(lessThanOrEqualTo(7)));
  });

  test('each rule that the sampler does not know gives NoSample at its path, and nothing throws', () {
    Checked<(String, String)> two(ObjectReader f) {
      final code = f.required('code', const TextRule(pattern: r'^[A-Z]{3}$', patternName: 'code'));
      return f.build(() => (code.value, ''));
    }

    final result = ObjectRule(two).samples();
    expect(issuesOf(result), ['cadence.no_sample /code']);
    expect(
      result.issuesOrNull?.firstOrNull?.kind,
      isA<NoSample>().having((kind) => kind.reason, 'reason', contains('Give examples')),
    );
    expect(issuesOf(Sampler(Random(1)).data(const SchemaDescription('something'))), ['cadence.no_sample ']);
    // A reference with no shape and no named description around it.
    const missing = SchemaDescription('ref', constraints: {'name': 'Missing'});
    expect(issuesOf(Sampler(Random(1)).data(missing)), ['cadence.no_sample ']);
  });

  test('the filters of a query give no filter, because each filter is optional', () {
    expect(
      Sampler(Random(1)).data(const SchemaDescription('filters')),
      isA<Pass<Object?>>().having((pass) => pass.value, 'value', isEmpty),
    );
  });

  test('a test that no value passes gives NoSample after 100 tries', () {
    final never = const Integer().refine((_) => false, (_) => const InvalidFormat(.uuid));
    final kind = never.samples().issuesOrNull?.singleOrNull?.kind;
    expect(kind, isA<NoSample>().having((found) => found.reason, 'reason', contains('100 tries')));
  });
}
