/// Generators of inputs that a schema must refuse, each with the issue that it must give.
library;

import 'dart:convert';
import 'dart:math';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:glados/glados.dart' show Generator, Shrinkable;
import 'package:matcher/expect.dart' show fail;

import 'arbitrary.dart';

/// The number of tries to make an input.
const _tries = 100;

/// An input that a schema must refuse, with the one issue that the schema must give.
final class InvalidInput {
  /// Makes an input with its expected [kind] at [pointer].
  const InvalidInput(this.data, {required this.kind, required this.pointer, required this.change});

  /// The Data to parse.
  final Object? data;

  /// The kind of the issue that the schema must give.
  final IssueKind kind;

  /// The JSON Pointer of the issue, relative to the value, for example `/lines/0/sku`. The value itself is `''`.
  final String pointer;

  /// What the generator changed, for example `a text one longer than maxLength`.
  final String change;

  /// Whether [issues] is exactly one issue with the [kind] at the [pointer].
  ///
  /// The two kinds are equal if they have the same code and the same params.
  bool isGivenBy(Issues issues) =>
      issues.length == 1 &&
      issues.first.code == kind.code &&
      Data.equals(issues.first.kind.params, kind.params) &&
      issues.first.at.pointer == pointer;

  @override
  String toString() => '$change at "$pointer": ${kind.code} ${kind.params}';
}

/// Gives `schema.invalid`, a generator of inputs that the schema must refuse.
extension InvalidSchema<T> on Schema<T> {
  /// A generator of inputs that this schema must refuse. See [arbitraryInvalid].
  Generator<InvalidInput> get invalid => arbitraryInvalid(this);
}

/// Gives `contract.invalid`, a generator of inputs that the schema of a contract must refuse.
extension InvalidContract<T> on Contract<T> {
  /// A generator of inputs that the schema of this contract must refuse. See [arbitraryInvalid].
  Generator<InvalidInput> get invalid => arbitraryInvalid(schema, description: describe());
}

/// A generator of inputs that [schema] must refuse. Each input has the one issue that the schema must give.
///
/// The generator makes correct Data, and then changes one value. These are the changes:
///
/// - Give a value of a different type: `TypeMismatch`.
/// - Remove a required field: `Required`. Give `null` to a field that is not nullable: `NullNotAllowed`.
/// - Add a field to a strict object: `UnknownField`.
/// - Give a text, a number, a decimal, bytes or a list out of its limits: `TooSmall` or `TooLarge`.
/// - Give a text that is not a choice, or a discriminator that is not a variant: `NotOneOf`.
/// - Give a text that does not have its format, for example a UUID: `InvalidFormat`.
///
/// A rule with a test, for example `Refine`, can refuse more values. The test of a rule cannot change the issue of
/// an input, because the rule examines the value only if the parse passes. For a recursive rule, give [shapes], as
/// for `arbitraryOf`.
Generator<InvalidInput> arbitraryInvalid<T>(
  Schema<T> schema, {
  SchemaDescription? description,
  ParseContext context = const ParseContext(),
  Map<String, Schema<Object?>> shapes = const {},
}) {
  final described = description ?? schema.describe();
  final valid = arbitraryData(described, shapes: shapes);
  final named = {for (final MapEntry(:key, :value) in shapes.entries) key: value.describe()};
  return (random, size) {
    for (var i = 0; i < _tries; i++) {
      final data = valid(random, size).value;
      if (schema.parse(data, context: context) case Fail()) continue;
      final changes = _collect((path: const [], named: named), described, data);
      if (changes.isEmpty) continue;
      final change = changes[random.nextInt(changes.length)];
      return Shrinkable(change.apply(data), () => const []);
    }
    return fail(
      'arbitraryInvalid: the schema "${described.name ?? described.type}" gave no invalid input in $_tries tries. '
      'A schema that accepts each value has no invalid input.',
    );
  };
}

/// Checks that [schema] refuses [count] inputs from [arbitraryInvalid], each with exactly its tagged issue.
///
/// The [seed] makes the inputs the same on each run. The check does not stop at the first input that fails. If one
/// or more inputs fail, the test fails, and the message lists each input with the issues that the schema gave.
///
/// ```dart
/// test('IncomingRefund refuses each invalid input', () => expectInvalidInputs(IncomingRefund.schema));
/// ```
void expectInvalidInputs<T>(
  Schema<T> schema, {
  int count = 100,
  int seed = 0,
  ParseContext context = const ParseContext(),
  Map<String, Schema<Object?>> shapes = const {},
}) {
  final problems = invalidInputProblems(schema, count: count, seed: seed, context: context, shapes: shapes);
  if (problems.isNotEmpty) {
    fail(
      'expectInvalidInputs: ${problems.length} of $count input(s) did not give exactly their issue:\n'
      '${problems.map((problem) => '  - $problem').join('\n')}',
    );
  }
}

/// Gives a line for each of [count] inputs from [arbitraryInvalid] that [schema] does not refuse with exactly its
/// issue. An empty list means that each input gave its issue.
///
/// The [description] is the description of the schema, for example the description of a contract with its name.
/// `expectInvalidInputs` and `expectRulesAgree` use this function.
List<String> invalidInputProblems<T>(
  Schema<T> schema, {
  SchemaDescription? description,
  int count = 100,
  int seed = 0,
  ParseContext context = const ParseContext(),
  Map<String, Schema<Object?>> shapes = const {},
}) {
  final random = Random(seed);
  final generator = arbitraryInvalid(schema, description: description, context: context, shapes: shapes);
  final problems = <String>[];
  for (var i = 0; i < count; i++) {
    final input = generator(random, i % 50 + 1).value;
    final gave = switch (schema.parse(input.data, context: context)) {
      Pass() => 'a Pass',
      Fail(:final issues) when input.isGivenBy(issues) => null,
      Fail(:final issues) => [
        for (final issue in issues) '${issue.code} ${issue.kind.params} at "${issue.at.pointer}"',
      ].join(', '),
    };
    if (gave != null) problems.add('input $i ($input) gave $gave');
  }
  return problems;
}

/// One change at the value at [path]. The [change] makes the new value from the old value.
final class _Change {
  _Change(
    this.path, {
    required this.change,
    required this.kind,
    required this.what,
    List<Object> issueAt = const [],
  }) : pointer = [...path, ...issueAt].map((segment) => '/${FieldKey('$segment').escaped}').join();

  final List<Object> path;
  final Object? Function(Object? value) change;
  final IssueKind kind;
  final String what;
  final String pointer;

  InvalidInput apply(Object? data) => .new(_replace(data, path, change), kind: kind, pointer: pointer, change: what);
}

/// The place of a value: its path in the Data, and the named shapes that a reference finds by the name.
typedef _Place = ({List<Object> path, Map<String, SchemaDescription> named});

/// The shape of a description, and the named shapes inside it.
typedef _Shape = ({SchemaDescription shape, Map<String, SchemaDescription> named});

/// The place of the value at the [key] or the index in the value at [place].
_Place _inside(_Place place, Object key) => (path: [...place.path, key], named: place.named);

/// A copy of [data] with the value at [path] changed by [change].
Object? _replace(Object? data, List<Object> path, Object? Function(Object? value) change) {
  if (path.isEmpty) return change(data);
  final [first, ...rest] = path;
  return switch ((data, first)) {
    (final Map<String, Object?> map, final String key) => {...map, key: _replace(map[key], rest, change)},
    (final List<Object?> list, final int index) => [...list]..[index] = _replace(list[index], rest, change),
    _ => data,
  };
}

/// The type of Data that a description expects, for `TypeMismatch`.
DataType? _expected(String type) => switch (type) {
  'string' || 'decimal' => .string,
  'integer' => .integer,
  'number' => .number,
  'boolean' => .boolean,
  'bytes' => .bytes,
  'list' => .array,
  'object' || 'map' || 'union' => .object,
  _ => null,
};

/// Gives each change of [value], and of the values in it. The [description] is the description of the value.
List<_Change> _collect(_Place place, SchemaDescription description, Object? value) {
  final resolved = _resolve(place.named, description);
  if (resolved == null || value == null) return const [];
  final (:shape, :named) = resolved;
  return [
    ?_typeChange(place.path, shape.type),
    ..._valueChanges((path: place.path, named: named), shape, value),
  ];
}

/// Gives the shape of [description], and the [named] shapes with the shape. A reference gives the shape that it names.
///
/// The first reference has the shape. A reference inside the shape finds it by the name. If a reference finds no
/// shape, gives `null`.
_Shape? _resolve(Map<String, SchemaDescription> named, SchemaDescription description) {
  if (description.type != 'ref') return _shapeOf(named, description);
  final name = description.constraints['name'];
  final found = description.children['shape'] ?? named[name];
  if (found == null) return null;
  return _shapeOf(name is String ? {...named, name: found} : named, found);
}

/// Gives the [shape] with the [named] shapes. If the shape has a name, the named shapes include it.
_Shape _shapeOf(Map<String, SchemaDescription> named, SchemaDescription shape) =>
    (shape: shape, named: shape.name == null ? named : {...named, shape.name!: shape});

/// Gives the change to a value of a different type, if the [type] expects a type of Data.
_Change? _typeChange(List<Object> path, String type) {
  final expected = _expected(type);
  if (expected == null) return null;
  final Object wrong = type == 'boolean' ? 7 : true;
  final received = type == 'boolean' ? DataType.integer : DataType.boolean;
  return _Change(
    path,
    change: (_) => wrong,
    kind: TypeMismatch(expected: expected, received: received),
    what: 'a value of a different type',
  );
}

/// Gives the changes of the [value] that the type of the [shape] allows, and the changes of the values in it.
List<_Change> _valueChanges(_Place place, SchemaDescription shape, Object value) {
  final (:path, named: _) = place;
  final constraints = shape.constraints;
  return switch ((shape.type, value)) {
    ('string', String()) => _text(path, constraints),
    ('integer', final int number) => _integer(path, constraints, number),
    ('number', num()) => _range(path, constraints['minimum'] as num?, constraints['maximum'] as num?),
    ('decimal', final String text) => _decimal(path, constraints, text),
    ('bytes', _) => _bytes(path, constraints),
    ('list', final List<Object?> items) => _list(place, shape, items),
    ('object', final Map<String, Object?> object) => _ObjectChanges(place, shape, object).all(),
    ('map', final Map<String, Object?> map) => [
      for (final MapEntry(:key, value: item) in map.entries)
        ..._collect(_inside(place, key), shape.children['value']!, item),
    ],
    ('union', final Map<String, Object?> object) => _union(place, shape, object),
    _ => const [],
  };
}

/// Gives the changes of a text: a text that is not a choice, a text with no format, or a text out of its length.
///
/// A text with a pattern has no change.
List<_Change> _text(List<Object> path, Map<String, Object?> constraints) => switch (constraints) {
  {'enum': final List<Object?> names} => [
    _Change(
      path,
      change: (_) => 'not_a_choice',
      kind: NotOneOf([...names.cast<String>()]),
      what: 'a text that is not a choice',
    ),
  ],
  {'format': final String format} => [?_formatChange(path, format)],
  _ when constraints.containsKey('pattern') => const [],
  _ => _textLength(path, constraints),
};

/// Gives the change to a text with no [format], if the generator knows the format.
_Change? _formatChange(List<Object> path, String format) => switch (_knownFormat(format)) {
  final known? => _Change(
    path,
    change: (_) => 'not valid',
    kind: InvalidFormat(known),
    what: 'a text with no $format format',
  ),
  null => null,
};

/// Gives the [Format] of the name [format], or `null` if the generator does not know it.
Format? _knownFormat(String format) => switch (format) {
  'uuid' => Format.uuid,
  'email' => Format.email,
  'timestamp' => Format.timestamp,
  'date' => Format.date,
  'uri' => Format.uri,
  _ => null,
};

/// Gives the changes to a text one longer than `maxLength`, and one shorter than `minLength`.
List<_Change> _textLength(List<Object> path, Map<String, Object?> constraints) => [
  if (constraints['maxLength'] case final int max)
    _Change(
      path,
      change: (_) => 'a' * (max + 1),
      kind: TooLarge(Bound(measure: .length, limit: max)),
      what: 'a text one longer than maxLength',
    ),
  if (constraints['minLength'] case final int min when min > 0)
    _Change(
      path,
      change: (_) => 'a' * (min - 1),
      kind: TooSmall(Bound(measure: .length, limit: min)),
      what: 'a text one shorter than minLength',
    ),
];

/// Gives the changes of the integer [number]: out of its range, or not a multiple of its step.
List<_Change> _integer(List<Object> path, Map<String, Object?> constraints, int number) {
  final min = constraints['minimum'] as int?;
  final max = constraints['maximum'] as int?;
  final step = constraints['multipleOf'] as int?;
  if (step == null) return _range(path, min, max);
  final other = number + 1 <= (max ?? (number + 1)) ? number + 1 : number - 1;
  if (step <= 1 || other < (min ?? other)) return const [];
  return [
    _Change(path, change: (_) => other, kind: NotMultipleOf(step), what: 'an integer that is not a multiple of $step'),
  ];
}

/// Gives the changes to a number below the [min], and above the [max].
List<_Change> _range(List<Object> path, num? min, num? max) => [
  if (min != null)
    _Change(
      path,
      change: (_) => min - 1,
      kind: TooSmall(Bound(measure: .value, limit: min)),
      what: 'a number below the minimum',
    ),
  if (max != null)
    _Change(
      path,
      change: (_) => max + 1,
      kind: TooLarge(Bound(measure: .value, limit: max)),
      what: 'a number above the maximum',
    ),
];

/// Gives the changes of the decimal [text]: below the minimum, above the maximum, or with too many digits.
List<_Change> _decimal(List<Object> path, Map<String, Object?> constraints, String text) => [
  if ((constraints['minimum'] as String?) case final minimum?) _decimalBelow(path, num.parse(minimum)),
  if ((constraints['maximum'] as String?) case final maximum?) _decimalAbove(path, num.parse(maximum)),
  ?_scaleChange(path, constraints, text),
];

/// Gives the change to a decimal below the [limit].
_Change _decimalBelow(List<Object> path, num limit) => _Change(
  path,
  change: (_) => '${limit.floor() - 1}',
  kind: TooSmall(Bound(measure: .value, limit: limit)),
  what: 'a decimal below the minimum',
);

/// Gives the change to a decimal above the [limit].
_Change _decimalAbove(List<Object> path, num limit) => _Change(
  path,
  change: (_) => '${limit.ceil() + 1}',
  kind: TooLarge(Bound(measure: .value, limit: limit)),
  what: 'a decimal above the maximum',
);

/// Gives the change to the decimal [text] with one more digit than `maxScale`.
///
/// If the decimal with the digit is out of the range, gives `null`. Thus the schema gives only one issue.
_Change? _scaleChange(List<Object> path, Map<String, Object?> constraints, String text) {
  final scale = constraints['maxScale'];
  if (scale is! int) return null;
  final digits = text.contains('.') ? text.length - text.indexOf('.') - 1 : 0;
  final longer = '$text${text.contains('.') ? '' : '.'}${'0' * (scale - digits)}1';
  final value = num.parse(longer);
  final minimum = constraints['minimum'] as String?;
  final maximum = constraints['maximum'] as String?;
  final inside = value >= num.parse(minimum ?? '$value') && value <= num.parse(maximum ?? '$value');
  if (!inside) return null;
  return _Change(
    path,
    change: (_) => longer,
    kind: TooLarge(Bound(measure: .scale, limit: scale)),
    what: 'a decimal with one more digit than maxScale',
  );
}

/// Gives the changes to bytes one longer than `maxLength`, and one shorter than `minLength`.
List<_Change> _bytes(List<Object> path, Map<String, Object?> constraints) => [
  if (constraints['maxLength'] case final int max)
    _Change(
      path,
      change: (_) => base64Url.encode(List.filled(max + 1, 0)),
      kind: TooLarge(Bound(measure: .bytes, limit: max)),
      what: 'bytes one longer than maxLength',
    ),
  if (constraints['minLength'] case final int min when min > 0)
    _Change(
      path,
      change: (_) => base64Url.encode(List.filled(min - 1, 0)),
      kind: TooSmall(Bound(measure: .bytes, limit: min)),
      what: 'bytes one shorter than minLength',
    ),
];

/// Gives the changes of the list [items] out of its size, and the changes of each item.
List<_Change> _list(_Place place, SchemaDescription shape, List<Object?> items) => [
  ..._listSize(place.path, shape.constraints, items),
  for (final (index, item) in items.indexed) ..._collect(_inside(place, index), shape.children['item']!, item),
];

/// Gives the changes to a list with one item fewer than `minItems`, and one item more than `maxItems`.
///
/// A list of unique items has no change for `maxItems`. A copy of an item would give a second issue.
List<_Change> _listSize(List<Object> path, Map<String, Object?> constraints, List<Object?> items) {
  final unique = constraints['unique'] == true || constraints['uniqueBy'] != null;
  return [
    if (constraints['minItems'] case final int min when min > 0)
      _Change(
        path,
        change: (_) => items.take(min - 1).toList(),
        kind: TooSmall(Bound(measure: .items, limit: min)),
        what: 'a list with one item fewer than minItems',
      ),
    if (constraints['maxItems'] case final int max when !unique && items.isNotEmpty)
      _Change(
        path,
        change: (_) => [...items, for (var i = items.length; i <= max; i++) items.first],
        kind: TooLarge(Bound(measure: .items, limit: max)),
        what: 'a list with one item more than maxItems',
      ),
  ];
}

/// The changes of an [object] with the description [shape], and of the values in it.
final class _ObjectChanges {
  _ObjectChanges(this.place, this.shape, this.object)
    : required = {...?(shape.constraints['required'] as List<Object?>?)?.cast<String>()};

  /// The place of the object.
  final _Place place;

  /// The description of the object.
  final SchemaDescription shape;

  /// The object to change.
  final Map<String, Object?> object;

  /// The keys that the object requires.
  final Set<String> required;

  /// Gives each change: the changes of each field, of each group, and a field that is not known.
  List<_Change> all() {
    final groups = togetherGroups(shape.constraints);
    final grouped = {for (final group in groups) ...group};
    return [
      for (final MapEntry(:key, value: child) in shape.children.entries)
        ..._field(key, child, grouped: grouped.contains(key)),
      for (final group in groups) ..._group(group),
      if (shape.constraints['strict'] != false) _unknown(),
    ];
  }

  /// Gives the changes of the field [key] with the description [child]: no field, `null`, and the changes of its
  /// value.
  ///
  /// A change of a key of a group also breaks the group, so the schema gives two issues. Thus a key of a group is
  /// [grouped], and it has no change for `Required` and `NullNotAllowed`.
  List<_Change> _field(String key, SchemaDescription child, {required bool grouped}) => [
    if (required.contains(key) && !grouped) ...[
      _without(key, kind: const Required(), what: 'no $key'),
      if (child.constraints['nullable'] != true) _withNull(key, kind: const NullNotAllowed(), what: 'null for $key'),
    ],
    if (object.containsKey(key)) ..._collect(_inside(place, key), child, object[key]),
  ];

  /// Gives the changes that break the complete [group]: remove one key, or give `null` to one key.
  ///
  /// The issue is `Inconsistent` at the key. A key that is required, or a `null` for a key that is not nullable,
  /// gives a second issue. Thus the function does not change these keys.
  List<_Change> _group(List<String> group) {
    if (!group.every(object.containsKey)) return const [];
    final kind = Inconsistent([...group], 'together');
    final values = group.every((key) => object[key] != null);
    final names = group.join(', ');
    return [
      for (final key in group)
        if (!required.contains(key)) ...[
          _without(key, kind: kind, what: 'no $key of the group $names'),
          if (values && _nullable(key)) _withNull(key, kind: kind, what: 'null for $key of the group $names'),
        ],
    ];
  }

  /// Whether the description of the field [key] allows `null`.
  bool _nullable(String key) => shape.children[key]?.constraints['nullable'] == true;

  /// Gives the change that removes the field [key].
  _Change _without(String key, {required IssueKind kind, required String what}) => _Change(
    place.path,
    change: (value) => {...value! as Map<String, Object?>}..remove(key),
    kind: kind,
    what: what,
    issueAt: [key],
  );

  /// Gives the change that gives `null` to the field [key].
  _Change _withNull(String key, {required IssueKind kind, required String what}) => _Change(
    place.path,
    change: (value) => {...value! as Map<String, Object?>, key: null},
    kind: kind,
    what: what,
    issueAt: [key],
  );

  /// Gives the change that adds a field that is not known.
  _Change _unknown() {
    const unknown = 'zz_unknown_field';
    return _Change(
      place.path,
      change: (value) => {...value! as Map<String, Object?>, unknown: 1},
      kind: const UnknownField(unknown),
      what: 'a field that is not known',
      issueAt: [unknown],
    );
  }
}

/// Gives the changes of a union: a discriminator that is not a variant, and the changes of the fields of the variant.
List<_Change> _union(_Place place, SchemaDescription shape, Map<String, Object?> object) {
  final constraints = shape.constraints;
  final discriminator = constraints['discriminator']! as String;
  final variant = shape.children[object[discriminator]];
  final closed = constraints['acceptsUnknown'] != true && constraints['tryEach'] != true;
  return [
    if (closed)
      _Change(
        place.path,
        change: (value) => {...value! as Map<String, Object?>, discriminator: 'zz_unknown_variant'},
        kind: NotOneOf(shape.children.keys.toList()),
        what: 'a discriminator that is not a variant',
        issueAt: [discriminator],
      ),
    if (variant != null && constraints['keepsFailures'] != true)
      ..._ObjectChanges(place, variant, {...object}..remove(discriminator)).all(),
  ];
}
