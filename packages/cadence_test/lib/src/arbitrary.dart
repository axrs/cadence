/// Generators of correct values for property tests.
library;

import 'dart:convert';
import 'dart:math';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:glados/glados.dart'
    show Generator, GeneratorUtils, Shrinkable, ShrinkableList, any, AnyUtils, IntAnys, DoubleAnys, BoolAny, ListAnys;
import 'package:matcher/expect.dart' show fail;

part 'arbitrary_scalars.dart';

/// The number of tries to make a value that the schema accepts.
const _tries = 100;

/// Gives `schema.arbitrary`, a `glados` generator of correct values for a schema.
///
/// ```dart
/// Glados(OutgoingProduct.schema.arbitrary).test('a product survives JSON', (product) { ... });
/// ```
extension ArbitrarySchema<T> on Schema<T> {
  /// A generator of values that this schema accepts.
  ///
  /// The generator makes Data from the description of the schema, and then parses the Data with the schema. Thus a
  /// rule with a test, for example `Refine`, gives only values that pass the test. If the generator cannot make a
  /// correct value in 100 tries, the test fails.
  ///
  /// A text with a `pattern` takes its values from the examples of the rule. If the rule has no examples, the
  /// test fails. Give examples to the rule.
  ///
  /// A shrunk value is also a value that the schema accepts.
  Generator<T> get arbitrary => arbitraryOf(this);
}

/// Gives `contract.arbitrary`, a `glados` generator of values that the schema of a contract accepts.
///
/// The description has the name of the contract, so a `Lazy` reference to that name needs no `shapes`.
extension ArbitraryContract<T> on Contract<T> {
  /// A generator of values that the schema of this contract accepts. See `ArbitrarySchema.arbitrary`.
  Generator<T> get arbitrary => _arbitrary(const {}, const ParseContext(), schema, description: describe());
}

/// A generator of values that [schema] accepts. Parse with [context]. The default is a JSON body.
///
/// This function is the same as `schema.arbitrary`, but you can give the [context]. A `Lazy` rule describes its
/// shape, so a recursive rule needs no [shapes]. See [arbitraryData].
Generator<T> arbitraryOf<T>(
  Schema<T> schema, {
  ParseContext context = const ParseContext(),
  Map<String, Schema<Object?>> shapes = const {},
}) {
  final description = schema.describe();
  return _arbitrary(shapes, context, schema, description: description);
}

Generator<T> _arbitrary<T>(
  Map<String, Schema<Object?>> shapes,
  ParseContext context,
  Schema<T> schema, {
  required SchemaDescription description,
}) {
  final data = arbitraryData(description, shapes: shapes);
  return (random, size) {
    for (var i = 0; i < _tries; i++) {
      final sample = data(random, size);
      if (schema.parse(sample.value, context: context) case Pass(:final value)) {
        return _Parsed(sample, value, schema: schema, context: context);
      }
    }
    return fail(
      'arbitrary: the schema "${description.name ?? description.type}" did not accept a value in $_tries tries. '
      'If the schema has a test, give it examples, or make the test less strict.',
    );
  };
}

/// A generator of Data that agrees with [description].
///
/// The Data is the wire form, for example a text for a timestamp. The Data agrees with the constraints of the
/// description, but not with a test that the description does not show. Use `schema.arbitrary` for typed values.
///
/// A `Lazy` rule is a reference to a shape by its name. The first reference has the shape. A description with the
/// same name that contains the reference also gives the shape, for example a `Contract`. If a reference has no
/// shape, and no description has the name, give the rule in [shapes].
/// Each level of the recursion halves the size, so the recursion stops.
Generator<Object?> arbitraryData(SchemaDescription description, {Map<String, Schema<Object?>> shapes = const {}}) =>
    _data(description, {for (final MapEntry(:key, :value) in shapes.entries) key: value.describe()});

/// The generator of [description]. The [named] map has the descriptions with a name that contain [description], so a
/// `ref` can find its shape.
Generator<Object?> _data(SchemaDescription description, Map<String, SchemaDescription> named, {bool orNull = true}) {
  final inside = description.name == null ? named : {...named, description.name!: description};
  final constraints = description.rules;
  final Generator<Object?> generator = switch (description.type) {
    'list' => _list(description, inside),
    'map' => _map(description, inside),
    'object' => _object(description.children, constraints, inside),
    'union' => _union(description, inside),
    'ref' => _ref(constraints.refName!, {
      ...inside,
      // The first reference has the shape. A reference inside the shape finds it by the name.
      constraints.refName!: ?description.children['shape'],
    }),
    _ => _atLeastOne(_scalar(description)),
  };
  return orNull && constraints.nullable ? _sometimesNull(generator) : generator;
}

/// Gives the groups of the constraint `together` of an object: the keys that come all together or not at all.
List<List<String>> togetherGroups(SchemaConstraints constraints) => [
  for (final group in constraints.together) group,
];

/// The generator of a description that has no children.
Generator<Object?> _scalar(SchemaDescription description) {
  final constraints = description.rules;
  return switch (description.type) {
    'string' => _text(constraints, description.examples),
    'integer' => _integer(constraints),
    'number' => _number(constraints),
    'decimal' => _decimal(constraints),
    'boolean' => any.bool,
    'bytes' => _bytes(constraints),
    final type => _unknown(type),
  };
}

/// Gives [generator] a size of 1 or more. A recursive shape can make the size 0, and a list of size 0 is empty.
Generator<Object?> _atLeastOne(Generator<Object?> generator) =>
    (random, size) => generator(random, max(size, 1));

/// The maximum number of items in a list or of keys in a map, if the rule has no maximum. The size of `glados` can
/// be 100 or more, and a list of objects with lists grows fast.
const _maxItems = 8;

Generator<Object?> _list(SchemaDescription description, Map<String, SchemaDescription> named) {
  final constraints = description.rules;
  final item = _data(description.children['item']!, named);
  final min = constraints.minItems ?? 0;
  final max = constraints.maxItems ?? (min + _maxItems);
  final uniqueBy = constraints.uniqueBy;
  final unique = constraints.unique || uniqueBy != null;
  return (random, size) {
    final length = min + random.nextInt(max - min + 1).clamp(0, size);
    final items = <Shrinkable<Object?>>[];
    for (var tries = 0; items.length < length && tries < length * 10; tries++) {
      final next = item(random, size);
      Object? keyOf(Object? value) => uniqueBy != null && value is Map<String, Object?> ? value[uniqueBy] : value;
      if (unique && items.any((other) => Data.equals(keyOf(other.value), keyOf(next.value)))) continue;
      items.add(next);
    }
    return ShrinkableList(items, min);
  };
}

Generator<Object?> _map(SchemaDescription description, Map<String, SchemaDescription> named) {
  final value = _data(description.children['value']!, named);
  final key = switch (description.children['key']) {
    final key? => _data(key, named),
    null => _letterText(1, 12),
  };
  final max = description.rules.maxKeys ?? _maxItems;
  return (random, size) {
    final length = random.nextInt(max + 1).clamp(0, size);
    final entries = <String, Shrinkable<Object?>>{};
    for (var tries = 0; entries.length < length && tries < length * 10; tries++) {
      if (key(random, size).value case final String name when !entries.containsKey(name)) {
        entries[name] = value(random, size);
      }
    }
    return _ShrinkableObject(entries, entries.keys.toSet());
  };
}

Generator<Object?> _object(
  Map<String, SchemaDescription> children,
  SchemaConstraints constraints,
  Map<String, SchemaDescription> named, {
  Map<String, Object?> fixed = const {},
}) {
  final groups = _groupsOf(children, constraints);
  final grouped = {for (final group in groups) ...group};
  // A key of a group gets no `null` of its own: the group gives `null` to each key or to no key.
  return _ObjectGenerator(
    required: {...constraints.required},
    groups: groups,
    fields: {
      for (final MapEntry(:key, :value) in children.entries)
        if (!grouped.contains(key)) key: _data(value, named),
    },
    values: {for (final key in grouped) key: _data(children[key]!, named, orNull: false)},
    nullable: {
      for (final key in grouped)
        if (children[key]?.rules.nullable ?? false) key,
    },
    fixed: fixed,
  ).generate;
}

/// Gives the groups of keys that the [constraints] keep together, with only the keys of the [children].
List<List<String>> _groupsOf(Map<String, SchemaDescription> children, SchemaConstraints constraints) => [
  for (final group in togetherGroups(constraints))
    [
      for (final key in group)
        if (children.containsKey(key)) key,
    ],
];

/// Makes the objects of a description: the [fixed] values, the [fields], and the keys of each group.
final class _ObjectGenerator {
  _ObjectGenerator({
    required this.required,
    required this.groups,
    required this.fields,
    required this.values,
    required this.nullable,
    required this.fixed,
  });

  /// The keys that the object requires.
  final Set<String> required;

  /// The groups of keys that are together: each key of a group, or no key.
  final List<List<String>> groups;

  /// The generator of each field that is not in a group.
  final Map<String, Generator<Object?>> fields;

  /// The generator of each key of a group. The generator gives no `null`.
  final Map<String, Generator<Object?>> values;

  /// The keys of a group that allow `null`.
  final Set<String> nullable;

  /// The values that each object has, for example the discriminator of a variant.
  final Map<String, Object?> fixed;

  /// Makes an object. The optional fields can shrink away.
  Shrinkable<Object?> generate(Random random, int size) {
    final entries = <String, Shrinkable<Object?>>{
      for (final MapEntry(:key, :value) in fixed.entries) key: Shrinkable(value, () => const []),
      ..._fieldEntries(random, size),
      for (final group in groups) ..._groupEntries(random, size, group),
    };
    return _ShrinkableObject(entries, fields.keys.where((key) => !required.contains(key)).toSet());
  }

  /// Gives each required field, and each optional field that the [random] keeps.
  Map<String, Shrinkable<Object?>> _fieldEntries(Random random, int size) => {
    for (final MapEntry(:key, :value) in fields.entries)
      if (required.contains(key) || random.nextBool()) key: value(random, size),
  };

  /// Gives the keys of the [group], or no key. A group of nullable keys can give `null` to each key.
  Map<String, Shrinkable<Object?>> _groupEntries(Random random, int size, List<String> group) {
    if (!group.any(required.contains) && random.nextBool()) return const {};
    final cleared = group.every(nullable.contains) && random.nextInt(10) == 0;
    return {
      for (final key in group) key: cleared ? Shrinkable<Object?>(null, () => const []) : values[key]!(random, size),
    };
  }
}

Generator<Object?> _union(SchemaDescription description, Map<String, SchemaDescription> named) {
  final discriminator = description.rules.discriminator!;
  final variants = {
    for (final MapEntry(:key, :value) in description.children.entries)
      key: _object(value.children, value.rules, named, fixed: {discriminator: key}),
  };
  if (variants.isEmpty) return _never('the union has no variant');
  final names = variants.keys.toList();
  return (random, size) => variants[names[random.nextInt(names.length)]]!(random, size);
}

/// The generator of the shape [name] that contains this `ref`. Each level of the recursion halves the size, so the
/// lists become empty and the recursion stops.
Generator<Object?> _ref(String name, Map<String, SchemaDescription> named) {
  final shape = named[name];
  if (shape == null) return _never('no shape has the name $name. Give the rule in shapes');
  Generator<Object?>? generator;
  return (random, size) => (generator ??= _data(shape, named))(random, size ~/ 2);
}
