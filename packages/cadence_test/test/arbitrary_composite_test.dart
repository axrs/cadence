import 'dart:math';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// 200 values from [generator], with sizes from 1 to 50.
List<T> samples<T>(Generator<T> generator, {int seed = 7}) {
  final random = Random(seed);
  return [for (var i = 0; i < 200; i++) generator(random, i % 50 + 1).value];
}

typedef Line = ({String sku, int quantity, String? note, bool gift});

Checked<Line> _line(ObjectReader f) {
  final sku = f.required('sku', const TextRule(minLength: 1, maxLength: 8));
  final quantity = f.required('quantity', const Integer(min: 1, max: 9));
  final note = f.optional('note', const TextRule(maxLength: 20));
  final gift = f.withDefault('gift', const Flag(), false);
  return f.build(() => (sku: sku.value, quantity: quantity.value, note: note.value, gift: gift.value));
}

const line = ObjectRule(_line);

Checked<String?> _named(ObjectReader f) {
  final nickname = f.nullable('nickname', const TextRule(minLength: 1));
  return f.build(() => nickname.value);
}

const lines = Many(line, minItems: 1, maxItems: 4, uniqueBy: 'sku');

Checked<int> _card(ObjectReader f) {
  final last4 = f.required('last4', const Integer(min: 0, max: 9999));
  return f.build(() => last4.value);
}

Checked<int> _invoice(ObjectReader f) {
  final days = f.required('days', const Integer(min: 7, max: 60));
  return f.build(() => -days.value);
}

const payment = Union<int>('type', {'card': ObjectRule(_card), 'invoice': ObjectRule(_invoice)});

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

void main() {
  test('an object has each required field, and only sometimes the optional fields', () {
    final values = samples(line.arbitrary);
    expect(values.map((value) => value.quantity), everyElement(inInclusiveRange(1, 9)));
    expect(values.map((value) => value.note), contains(isNull));
    expect(values.map((value) => value.note), contains(isNotNull));
    expect(values.map((value) => value.gift).toSet(), {true, false});
  });

  test('a nullable field is present, and sometimes null', () {
    final data = samples(arbitraryData(const ObjectRule(_named).describe()));
    expect(data, everyElement(containsPair('nickname', anything)));
    expect(data.map((value) => (value! as Map)['nickname']), contains(isNull));
  });

  test('a list agrees with its lengths and uniqueBy, a property of each sample', () {
    final values = samples(lines.arbitrary);
    expect(values.map((value) => value.length), everyElement(inInclusiveRange(1, 4)));
    expect(
      values,
      everyElement(predicate<List<Line>>((value) => value.map((line) => line.sku).toSet().length == value.length)),
    );
  });

  test('a unique list has no item two times, a property of each sample', () {
    final unique = samples(const Many(Integer(min: 0, max: 3), unique: true, maxItems: 4).arbitrary);
    expect(unique, everyElement(predicate<List<int>>((list) => list.toSet().length == list.length)));
  });

  test('a map agrees with its key rule and maxKeys', () {
    const tags = MapOf(
      Integer(min: 0),
      key: TextRule(pattern: r'^[a-z]+$', patternName: 'tag', examples: ['a', 'b', 'c']),
      maxKeys: 2,
    );
    final values = samples(tags.arbitrary);
    expect(values.map((value) => value.length), everyElement(lessThanOrEqualTo(2)));
    expect(values.expand((value) => value.keys).toSet(), {'a', 'b', 'c'});
  });

  test('a union gives each variant with its discriminator', () {
    final values = samples(payment.arbitrary);
    expect(values.where((value) => value >= 0), isNotEmpty);
    expect(values.where((value) => value < 0), isNotEmpty);
    final data = samples(arbitraryData(payment.describe()));
    expect(data.map((value) => (value! as Map)['type']).toSet(), {'card', 'invoice'});
  });

  test('a recursive rule stops, and gives more than one level', () {
    final values = samples(arbitraryOf(category(), shapes: {'Category': category()}));
    expect(values.map((value) => value.depth).reduce(max), greaterThan(1));
    expect(
      values.map((value) => value.depth),
      everyElement(lessThanOrEqualTo(7)),
      reason: 'the root and 6 levels of Lazy',
    );
  });

  test('a contract with the name of a reference needs no shapes', () {
    final contract = Contract<Category>(name: 'Category', schema: category(), toData: (_) => null);
    expect(samples(contract.arbitrary).map((value) => value.depth).reduce(max), greaterThan(1));
  });

  test('a Lazy rule describes its shape, so a rule with no name needs no shapes', () {
    expect(samples(arbitraryOf(category())).map((value) => value.depth).reduce(max), greaterThan(1));
  });

  test('a reference with no shape fails the test, and tells you to give shapes', () {
    const missing = SchemaDescription('ref', constraints: {'name': 'Missing'});
    expect(
      () => arbitraryData(missing)(Random(1), 50),
      throwsA(isA<TestFailure>().having((failure) => failure.message, 'message', contains('Give the rule in shapes'))),
    );
  });

  test('a shrink of an object removes an optional field or shrinks a value, and the schema accepts it', () {
    final value = line.arbitrary(Random(5), 30);
    final shrunk = value.shrink().take(30).map((smaller) => smaller.value).toList();
    expect(shrunk, isNotEmpty);
    expect(shrunk.map((value) => value.quantity), everyElement(inInclusiveRange(1, 9)));
  });

  group('Glados', () {
    Glados(lines.arbitrary).test('the lines survive their wire form', (value) {
      final data = [
        for (final line in value) {'sku': line.sku, 'quantity': line.quantity, 'note': ?line.note, 'gift': line.gift},
      ];
      expect(lines.parse(data).valueOrNull, value);
    });
  });
}
