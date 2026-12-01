/// Generators of correct values for property tests.
library;

import 'dart:convert';
import 'dart:math';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:glados/glados.dart'
    show Generator, GeneratorUtils, Shrinkable, ShrinkableList, any, AnyUtils, IntAnys, DoubleAnys, BoolAny, ListAnys;
import 'package:matcher/expect.dart' show fail;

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
  final constraints = description.constraints;
  final Generator<Object?> generator = switch (description.type) {
    'list' => _list(description, inside),
    'map' => _map(description, inside),
    'object' => _object(description.children, constraints, inside),
    'union' => _union(description, inside),
    'ref' => _ref(constraints['name']! as String, {
      ...inside,
      // The first reference has the shape. A reference inside the shape finds it by the name.
      constraints['name']! as String: ?description.children['shape'],
    }),
    _ => _atLeastOne(_scalar(description)),
  };
  return orNull && constraints['nullable'] == true ? _sometimesNull(generator) : generator;
}

/// Gives the groups of the constraint `together` of an object: the keys that come all together or not at all.
List<List<String>> togetherGroups(Map<String, Object?> constraints) => [
  for (final group in constraints['together'] as List<Object?>? ?? const [])
    if (group is List<Object?>) group.whereType<String>().toList(),
];

/// The generator of a description that has no children.
Generator<Object?> _scalar(SchemaDescription description) {
  final constraints = description.constraints;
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
  final constraints = description.constraints;
  final item = _data(description.children['item']!, named);
  final min = constraints['minItems'] as int? ?? 0;
  final max = constraints['maxItems'] as int? ?? (min + _maxItems);
  final uniqueBy = constraints['uniqueBy'] as String?;
  final unique = constraints['unique'] == true || uniqueBy != null;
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
  final max = description.constraints['maxKeys'] as int? ?? _maxItems;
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
  Map<String, Object?> constraints,
  Map<String, SchemaDescription> named, {
  Map<String, Object?> fixed = const {},
}) {
  final groups = _groupsOf(children, constraints);
  final grouped = {for (final group in groups) ...group};
  // A key of a group gets no `null` of its own: the group gives `null` to each key or to no key.
  return _ObjectGenerator(
    required: {...?(constraints['required'] as List<Object?>?)?.cast<String>()},
    groups: groups,
    fields: {
      for (final MapEntry(:key, :value) in children.entries)
        if (!grouped.contains(key)) key: _data(value, named),
    },
    values: {for (final key in grouped) key: _data(children[key]!, named, orNull: false)},
    nullable: {
      for (final key in grouped)
        if (children[key]?.constraints['nullable'] == true) key,
    },
    fixed: fixed,
  ).generate;
}

/// Gives the groups of keys that the [constraints] keep together, with only the keys of the [children].
List<List<String>> _groupsOf(Map<String, SchemaDescription> children, Map<String, Object?> constraints) => [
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
  final discriminator = description.constraints['discriminator']! as String;
  final variants = {
    for (final MapEntry(:key, :value) in description.children.entries)
      key: _object(value.children, value.constraints, named, fixed: {discriminator: key}),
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

Generator<Object?> _text(Map<String, Object?> constraints, List<Object?> examples) {
  if (constraints['enum'] case final List<Object?> names) return _pick(names);
  if (constraints['pattern'] case final String pattern) return _fromExamples(examples, 'the pattern $pattern');
  return switch (constraints['format']) {
    'uuid' => _uuid,
    'email' => _email,
    'timestamp' => _timestamp,
    'date' => _date,
    'uri' => _uri(constraints),
    _ => _plainText(constraints),
  };
}

const _letters = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
const _lowerLetters = 'abcdefghijklmnopqrstuvwxyz';

Generator<String> _letterText(int? min, int? max, {String chars = _letters}) => any
    .listWithLengthInRange(min ?? 0, max == null ? null : max + 1, _pick(chars.split('')))
    .map((letters) => letters.join());

Generator<Object?> _plainText(Map<String, Object?> constraints) =>
    _letterText(constraints['minLength'] as int?, constraints['maxLength'] as int?);

Generator<Object?> _fromExamples(List<Object?> examples, String what) {
  if (examples.isNotEmpty) return _pick(examples);
  return (_, _) => fail('arbitrary: no generator for $what. Give examples to the rule.');
}

/// A generator that picks one of the [values]. Each value has the same chance. A shrink is a value nearer to the
/// start of the list.
///
/// The `choose` of `glados` picks only from the first values when the size is small, and refuses a repeated value.
Generator<T> _pick<T>(List<T> values) =>
    (random, _) => _picked(values, random.nextInt(values.length));

Shrinkable<T> _picked<T>(List<T> values, int index) =>
    // The index comes from this list, so it is always in the range.
    // ignore: avoid-unsafe-collection-methods
    .new(values[index], () => [if (index > 0) _picked(values, index - 1)]);

/// A generator with no shrink.
Generator<T> _simple<T>(T Function(Random random, int size) make) =>
    (random, size) => Shrinkable(make(random, size), () => const []);

String _hex(Random random, int length) =>
    [for (var i = 0; i < length; i++) random.nextInt(16).toRadixString(16)].join();

final Generator<Object?> _uuid = _simple(
  (random, _) =>
      '${_hex(random, 8)}-${_hex(random, 4)}-4${_hex(random, 3)}-${'89ab'[random.nextInt(4)]}${_hex(random, 3)}-${_hex(random, 12)}',
);

final Generator<Object?> _email = _simple((random, size) {
  String word() =>
      [for (var i = 0; i <= random.nextInt(max(size, 1) % 12 + 1); i++) _lowerLetters[random.nextInt(26)]].join();
  return '${word()}@${word()}.example';
});

/// A time between the years 1970 and 2100, in UTC, with milliseconds.
DateTime _time(Random random) =>
    .fromMillisecondsSinceEpoch(random.nextInt(1 << 32) * 1000 + random.nextInt(1000), isUtc: true);

final Generator<Object?> _timestamp = _simple((random, _) => _time(random).toIso8601String());

final Generator<Object?> _date = _simple((random, _) => _time(random).toIso8601String().substring(0, 10));

Generator<Object?> _uri(Map<String, Object?> constraints) {
  final schemes = (constraints['schemes'] as List<Object?>?)?.cast<String>() ?? const ['https'];
  final maxLength = constraints['maxLength'] as int?;
  return _simple((random, size) {
    final scheme = schemes[random.nextInt(schemes.length)];
    final path = [for (var i = 0; i < random.nextInt(size + 1); i++) _lowerLetters[random.nextInt(26)]].join();
    final uri = '$scheme://host.example/$path';
    return maxLength == null || uri.length <= maxLength
        ? uri
        : uri.substring(0, max(maxLength, '$scheme://h.e'.length));
  });
}

Generator<Object?> _integer(Map<String, Object?> constraints) {
  final min = constraints['minimum'] as int?;
  final max = constraints['maximum'] as int?;
  final step = constraints['multipleOf'] as int? ?? 1;
  final low = min == null ? null : (min / step).ceil();
  final high = max == null ? null : (max / step).floor();
  if (low != null && high != null && low > high) {
    return _never('no integer from ${min ?? 'any'} to ${max ?? 'any'} is a multiple of $step');
  }
  return any.intInRange(low, high == null ? null : high + 1).map((value) => value * step);
}

Generator<Object?> _number(Map<String, Object?> constraints) {
  final min = (constraints['minimum'] as num?)?.toDouble();
  final max = (constraints['maximum'] as num?)?.toDouble();
  if (min != null && max != null && min == max) return any.always(min);
  return any.doubleInRange(min, max);
}

Generator<Object?> _decimal(Map<String, Object?> constraints) {
  final scale = min(constraints['maxScale'] as int? ?? 2, 6);
  final factor = pow(10, scale);
  final minimum = constraints['minimum'] as String?;
  final maximum = constraints['maximum'] as String?;
  final low = minimum == null ? null : _units(minimum, scale, factor, up: true);
  final high = maximum == null ? null : _units(maximum, scale, factor, up: false);
  if (low != null && high != null && low > high) {
    return _never('no decimal from ${minimum ?? 'any'} to ${maximum ?? 'any'} has the scale $scale');
  }
  return any.intInRange(low, high == null ? null : high + 1).map((units) => _decimalText(units, scale));
}

/// Gives the decimal [text] in units of 10 to the power of -[scale], with no rounding error.
///
/// If [up] is `true`, a value between two units gives the higher unit. Else it gives the lower unit. The calculation
/// uses `BigInt`, because `1.1 * 100` with a `double` is `110.00000000000001`. A text in another form, for example
/// `1e3`, uses the [factor] with a `double`.
int _units(String text, int scale, num factor, {required bool up}) {
  final match = _plainDecimal.firstMatch(text.trim());
  if (match == null) {
    final scaled = num.parse(text) * factor;
    return up ? scaled.ceil() : scaled.floor();
  }
  final negative = match[1] == '-';
  final fraction = match[3] ?? '';
  final kept = fraction.padRight(scale, '0').substring(0, scale);
  final rest = fraction.length > scale && fraction.substring(scale).contains(RegExp('[1-9]'));
  var units = BigInt.parse('${match[2] ?? ''}$kept');
  // Without the rest, the value moves to zero. Thus a rest moves a positive value up, or a negative value down.
  if (rest && up != negative) units += .one;
  return (negative ? -units : units).toInt();
}

/// A decimal text with no exponent, for example `-19.95`.
final _plainDecimal = RegExp(r'^([+-]?)([0-9]+)(?:\.([0-9]*))?$');

/// The decimal text of [units] divided by 10 to the power of [scale], for example `-1995` and `2` give `-19.95`.
String _decimalText(int units, int scale) {
  if (scale == 0) return '$units';
  final digits = units.abs().toString().padLeft(scale + 1, '0');
  final point = digits.length - scale;
  return '${units < 0 ? '-' : ''}${digits.substring(0, point)}.${digits.substring(point)}';
}

Generator<Object?> _bytes(Map<String, Object?> constraints) {
  final min = constraints['minLength'] as int?;
  final max = constraints['maxLength'] as int?;
  return any
      .listWithLengthInRange(min ?? 0, max == null ? null : max + 1, any.intInRange(0, 256))
      .map((bytes) => base64Url.encode(bytes));
}

Generator<Object?> _sometimesNull(Generator<Object?> generator) => (random, size) {
  if (random.nextInt(10) == 0) return Shrinkable<Object?>(null, () => const []);
  return generator.nullable(random, size);
};

Generator<Object?> _never(String reason) =>
    (_, _) => fail('arbitrary: $reason.');

Generator<Object?> _unknown(String type) => _never('no generator for the type $type');

/// A value that a schema accepts, with the Data that gave it. A shrink is also a value that the schema accepts.
///
/// If the schema does not accept a shrink of the Data, this value tries the shrinks of that shrink.
/// An object or a map. A shrink removes one of the [optional] keys, or shrinks one value.
final class _ShrinkableObject implements Shrinkable<Object?> {
  _ShrinkableObject(this.entries, this.optional);

  final Map<String, Shrinkable<Object?>> entries;
  final Set<String> optional;

  @override
  Map<String, Object?> get value => {for (final MapEntry(:key, value: item) in entries.entries) key: item.value};

  @override
  Iterable<Shrinkable<Object?>> shrink() sync* {
    for (final key in entries.keys) {
      if (optional.contains(key)) yield _ShrinkableObject({...entries}..remove(key), optional);
    }
    for (final MapEntry(:key, value: item) in entries.entries) {
      for (final smaller in item.shrink()) {
        yield _ShrinkableObject({...entries, key: smaller}, optional);
      }
    }
  }
}

final class _Parsed<T> implements Shrinkable<T> {
  _Parsed(this.data, this.value, {required this.schema, required this.context});

  final Shrinkable<Object?> data;
  final Schema<T> schema;
  final ParseContext context;

  @override
  final T value;

  @override
  Iterable<Shrinkable<T>> shrink() sync* {
    // If the schema does not accept a shrink, look at the shrinks of that shrink. Stop after a limit of tries.
    final waiting = [...data.shrink()];
    for (var tries = 0; waiting.isNotEmpty && tries < _tries; tries++) {
      final smaller = waiting.removeAt(0);
      if (schema.parse(smaller.value, context: context) case Pass(:final value)) {
        yield _Parsed(smaller, value, schema: schema, context: context);
      } else {
        waiting.addAll(smaller.shrink().take(2));
      }
    }
  }
}
