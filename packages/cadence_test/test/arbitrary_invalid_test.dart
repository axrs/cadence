import 'dart:math';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

enum Colour { red, green, blue }

Checked<Object?> _line(ObjectReader f) {
  final sku = f.required('sku', const TextRule(minLength: 1, maxLength: 8));
  final quantity = f.required('quantity', const Integer(min: 1, max: 9));
  final price = f.required('price', const DecimalRule(maxScale: 2, min: '0.01', max: '999.99'));
  final colour = f.optional('colour', const Choice(Colour.values));
  final note = f.nullable('note', const TextRule(maxLength: 20));
  final at = f.optional('at', const Timestamp());
  final id = f.optional('id', const Uuid());
  final photo = f.optional('photo', const Bytes(minLength: 1, maxLength: 4));
  final gift = f.withDefault('gift', const Flag(), false);
  return f.build(
    () => [
      sku.value,
      quantity.value,
      price.value,
      colour.value,
      note.value,
      at.value,
      id.value,
      photo.value,
      gift.value,
    ],
  );
}

const line = ObjectRule(_line);

Checked<int> _card(ObjectReader f) {
  final last4 = f.required('last4', const Integer(min: 0, max: 9999));
  return f.build(() => last4.value);
}

Checked<int> _invoice(ObjectReader f) {
  final days = f.required('days', const Number(min: 7, max: 60));
  return f.build(() => -days.value.round());
}

Checked<Object?> _order(ObjectReader f) {
  final lines = f.required('lines', const Many(line, minItems: 1, maxItems: 3, uniqueBy: 'sku'));
  final tags = f.optional('tags', const Many(TextRule(maxLength: 4), maxItems: 2));
  final payment = f.required(
    'payment',
    const Union<int>('type', {'card': ObjectRule(_card), 'invoice': ObjectRule(_invoice)}),
  );
  final metadata = f.optional('metadata', const MapOf(Integer(min: 0, max: 5)));
  final email = f.optional('email', const Email());
  final step = f.optional('step', const Integer(min: 0, max: 100, multipleOf: 5));
  return f.build(() => [lines.value, tags.value, payment.value, metadata.value, email.value, step.value]);
}

const order = ObjectRule(_order);

Checked<Object?> _category(ObjectReader f) {
  final name = f.required('name', const TextRule(minLength: 1, maxLength: 5));
  final children = f.withDefault(
    'children',
    const Many(Lazy(category, name: 'Category', maxDepth: 6)),
    const <Object?>[],
  );
  return f.build(() => [name.value, children.value]);
}

Schema<Object?> category() => const ObjectRule(_category);

/// The changes of 2000 inputs from [schema].
Set<String> changes(Schema<Object?> schema) {
  final random = Random(1);
  return {for (var i = 0; i < 2000; i++) schema.invalid(random, i % 50 + 1).value.change};
}

void main() {
  group('each input gives exactly its tagged issue at its pointer', () {
    test('an object with each scalar rule', () => expectInvalidInputs(line, count: 300));
    test('an order with lists, a union, a map and a nested object', () => expectInvalidInputs(order, count: 300));
    test('a recursive rule', () => expectInvalidInputs(category(), count: 100, shapes: {'Category': category()}));
    test('a scalar rule', () {
      expectInvalidInputs(const TextRule(minLength: 2, maxLength: 3));
      expectInvalidInputs(const Choice(Colour.values));
      expectInvalidInputs(const Integer(min: 1));
      expectInvalidInputs(const DateOnly());
      expectInvalidInputs(const TextRule.uri());
    });
  });

  test('the inputs use each kind of change', () {
    expect(
      changes(order).union(changes(line)),
      containsAll([
        'a value of a different type',
        'no sku',
        'null for quantity',
        'a field that is not known',
        'a text one longer than maxLength',
        'a text one shorter than minLength',
        'a number below the minimum',
        'a number above the maximum',
        'a decimal below the minimum',
        'a decimal above the maximum',
        'a decimal with one more digit than maxScale',
        'a text that is not a choice',
        'a text with no uuid format',
        'a text with no email format',
        'a text with no timestamp format',
        'bytes one longer than maxLength',
        'bytes one shorter than minLength',
        'a list with one item fewer than minItems',
        'a list with one item more than maxItems',
        'a discriminator that is not a variant',
        'an integer that is not a multiple of 5',
      ]),
    );
  });

  test('an input shows its change, its pointer and its issue', () {
    final input = const TextRule(maxLength: 2).invalid(Random(1), 10).value;
    expect('$input', anyOf(contains('at "": cadence.type_mismatch'), contains('at "": cadence.too_large')));
  });

  test('contract.invalid uses the name of the contract for a reference', () {
    final contract = Contract<Object?>(name: 'Category', schema: category(), toData: (value) => value);
    final input = contract.invalid(Random(1), 30).value;
    expect(input.isGivenBy(category().parse(input.data).issuesOrNull!), isTrue);
  });

  test('a rule with a test passes, and a schema that accepts an input fails the test', () {
    // A rule with a test examines the value only if the parse passes, so the test does not change the issue.
    expectInvalidInputs(const Integer(min: 0, max: 9).refine((value) => value.isEven, (_) => const NullNotAllowed()));
    expect(
      () => expectInvalidInputs(const _Lenient(), count: 5),
      throwsA(
        isA<TestFailure>().having(
          (failure) => failure.message,
          'message',
          allOf(contains('5 of 5 input(s)'), contains('gave a Pass')),
        ),
      ),
    );
  });
}

/// A rule for an integer that also accepts each other value.
final class _Lenient extends Schema<Object?> {
  const _Lenient();

  @override
  Checked<Object?> check(ParseContext context, Object? data) => Pass(data);

  @override
  SchemaDescription describe() => const SchemaDescription('integer', constraints: {'minimum': 0});
}
