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
  const InvalidInput(this.data, this.kind, this.pointer, this.change);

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
      final changes = <_Change>[];
      _collect(described, data, const [], named, changes);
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
  _Change(this.path, this.change, this.kind, this.what, {List<Object> issueAt = const []})
    : pointer = [...path, ...issueAt].map((segment) => '/${_escape('$segment')}').join();

  final List<Object> path;
  final Object? Function(Object? value) change;
  final IssueKind kind;
  final String what;
  final String pointer;

  InvalidInput apply(Object? data) => .new(_replace(data, path, change), kind, pointer, what);
}

String _escape(String key) => key.replaceAll('~', '~0').replaceAll('/', '~1');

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

/// Adds each change of [value], and of the values in it, to [changes].
void _collect(
  SchemaDescription description,
  Object? value,
  List<Object> path,
  Map<String, SchemaDescription> named,
  List<_Change> changes,
) {
  var shape = description;
  if (shape.type == 'ref') {
    // The first reference has the shape. A reference inside the shape finds it by the name.
    final found = shape.children['shape'] ?? named[shape.constraints['name']];
    if (found == null) return;
    final name = shape.constraints['name'];
    if (name is String) named = {...named, name: found};
    shape = found;
  }
  final inside = shape.name == null ? named : {...named, shape.name!: shape};
  if (value == null) return;
  final constraints = shape.constraints;
  if (_expected(shape.type) case final expected?) {
    final wrong = shape.type == 'boolean' ? 7 : true;
    final received = wrong == true ? DataType.boolean : DataType.integer;
    changes.add(
      _Change(path, (_) => wrong, TypeMismatch(expected: expected, received: received), 'a value of a different type'),
    );
  }
  switch ((shape.type, value)) {
    case ('string', String()):
      _text(constraints, path, changes);
    case ('integer', final int number):
      _integer(constraints, number, path, changes);
    case ('number', num()):
      _range(constraints['minimum'] as num?, constraints['maximum'] as num?, path, changes);
    case ('decimal', final String text):
      _decimal(constraints, text, path, changes);
    case ('bytes', _):
      _bytes(constraints, path, changes);
    case ('list', final List<Object?> items):
      _list(shape, items, path, inside, changes);
    case ('object', final Map<String, Object?> object):
      _object(shape, object, path, inside, changes);
    case ('map', final Map<String, Object?> map):
      for (final MapEntry(:key, value: item) in map.entries) {
        _collect(shape.children['value']!, item, [...path, key], inside, changes);
      }
    case ('union', final Map<String, Object?> object):
      _union(shape, object, path, inside, changes);
  }
}

void _text(Map<String, Object?> constraints, List<Object> path, List<_Change> changes) {
  if (constraints['enum'] case final List<Object?> names) {
    changes.add(
      _Change(path, (_) => 'not_a_choice', NotOneOf([...names.cast<String>()]), 'a text that is not a choice'),
    );
    return;
  }
  if (constraints['format'] case final String format) {
    final known = switch (format) {
      'uuid' => Format.uuid,
      'email' => Format.email,
      'timestamp' => Format.timestamp,
      'date' => Format.date,
      'uri' => Format.uri,
      _ => null,
    };
    if (known != null) {
      changes.add(_Change(path, (_) => 'not valid', InvalidFormat(known), 'a text with no $format format'));
    }
    return;
  }
  if (constraints.containsKey('pattern')) return;
  if (constraints['maxLength'] case final int max) {
    changes.add(
      _Change(
        path,
        (_) => 'a' * (max + 1),
        TooLarge(Bound(measure: .length, limit: max)),
        'a text one longer than maxLength',
      ),
    );
  }
  if (constraints['minLength'] case final int min when min > 0) {
    changes.add(
      _Change(
        path,
        (_) => 'a' * (min - 1),
        TooSmall(Bound(measure: .length, limit: min)),
        'a text one shorter than minLength',
      ),
    );
  }
}

void _integer(Map<String, Object?> constraints, int number, List<Object> path, List<_Change> changes) {
  final min = constraints['minimum'] as int?;
  final max = constraints['maximum'] as int?;
  final step = constraints['multipleOf'] as int?;
  if (step == null) {
    _range(min, max, path, changes);
    return;
  }
  final other = number + 1 <= (max ?? (number + 1)) ? number + 1 : number - 1;
  if (step > 1 && other >= (min ?? other)) {
    changes.add(_Change(path, (_) => other, NotMultipleOf(step), 'an integer that is not a multiple of $step'));
  }
}

void _range(num? min, num? max, List<Object> path, List<_Change> changes) {
  if (min != null) {
    changes.add(
      _Change(path, (_) => min - 1, TooSmall(Bound(measure: .value, limit: min)), 'a number below the minimum'),
    );
  }
  if (max != null) {
    changes.add(
      _Change(path, (_) => max + 1, TooLarge(Bound(measure: .value, limit: max)), 'a number above the maximum'),
    );
  }
}

void _decimal(Map<String, Object?> constraints, String text, List<Object> path, List<_Change> changes) {
  final minimum = constraints['minimum'] as String?;
  final maximum = constraints['maximum'] as String?;
  if (minimum != null) {
    final limit = num.parse(minimum);
    changes.add(
      _Change(
        path,
        (_) => '${limit.floor() - 1}',
        TooSmall(Bound(measure: .value, limit: limit)),
        'a decimal below the minimum',
      ),
    );
  }
  if (maximum != null) {
    final limit = num.parse(maximum);
    changes.add(
      _Change(
        path,
        (_) => '${limit.ceil() + 1}',
        TooLarge(Bound(measure: .value, limit: limit)),
        'a decimal above the maximum',
      ),
    );
  }
  if (constraints['maxScale'] case final int scale) {
    final digits = text.contains('.') ? text.length - text.indexOf('.') - 1 : 0;
    final longer = '$text${text.contains('.') ? '' : '.'}${'0' * (scale - digits)}1';
    final value = num.parse(longer);
    final inside = value >= num.parse(minimum ?? '$value') && value <= num.parse(maximum ?? '$value');
    if (inside) {
      changes.add(
        _Change(
          path,
          (_) => longer,
          TooLarge(Bound(measure: .scale, limit: scale)),
          'a decimal with one more digit than maxScale',
        ),
      );
    }
  }
}

void _bytes(Map<String, Object?> constraints, List<Object> path, List<_Change> changes) {
  if (constraints['maxLength'] case final int max) {
    changes.add(
      _Change(
        path,
        (_) => base64Url.encode(List.filled(max + 1, 0)),
        TooLarge(Bound(measure: .bytes, limit: max)),
        'bytes one longer than maxLength',
      ),
    );
  }
  if (constraints['minLength'] case final int min when min > 0) {
    changes.add(
      _Change(
        path,
        (_) => base64Url.encode(List.filled(min - 1, 0)),
        TooSmall(Bound(measure: .bytes, limit: min)),
        'bytes one shorter than minLength',
      ),
    );
  }
}

void _list(
  SchemaDescription shape,
  List<Object?> items,
  List<Object> path,
  Map<String, SchemaDescription> named,
  List<_Change> changes,
) {
  final constraints = shape.constraints;
  if (constraints['minItems'] case final int min when min > 0) {
    changes.add(
      _Change(
        path,
        (_) => items.take(min - 1).toList(),
        TooSmall(Bound(measure: .items, limit: min)),
        'a list with one item fewer than minItems',
      ),
    );
  }
  // The `when` clause of the next statement reads this value.
  // ignore: move-variable-closer-to-its-usage
  final unique = constraints['unique'] == true || constraints['uniqueBy'] != null;
  if (constraints['maxItems'] case final int max when !unique && items.isNotEmpty) {
    changes.add(
      _Change(
        path,
        (_) => [...items, for (var i = items.length; i <= max; i++) items.first],
        TooLarge(Bound(measure: .items, limit: max)),
        'a list with one item more than maxItems',
      ),
    );
  }
  for (final (index, item) in items.indexed) {
    _collect(shape.children['item']!, item, [...path, index], named, changes);
  }
}

void _object(
  SchemaDescription shape,
  Map<String, Object?> object,
  List<Object> path,
  Map<String, SchemaDescription> named,
  List<_Change> changes,
) {
  final required = {...?(shape.constraints['required'] as List<Object?>?)?.cast<String>()};
  final groups = togetherGroups(shape.constraints);
  final grouped = {for (final group in groups) ...group};
  for (final MapEntry(:key, value: child) in shape.children.entries) {
    // A change of a key of a group also breaks the group, so the schema gives two issues.
    if (required.contains(key) && !grouped.contains(key)) {
      changes.add(
        _Change(
          path,
          (value) => {...value! as Map<String, Object?>}..remove(key),
          const Required(),
          'no $key',
          issueAt: [key],
        ),
      );
      if (child.constraints['nullable'] != true) {
        changes.add(
          _Change(
            path,
            (value) => {...value! as Map<String, Object?>, key: null},
            const NullNotAllowed(),
            'null for $key',
            issueAt: [key],
          ),
        );
      }
    }
    if (object.containsKey(key)) _collect(child, object[key], [...path, key], named, changes);
  }
  for (final group in groups) {
    _group(shape, group, object, path, required, changes);
  }
  if (shape.constraints['strict'] != false) {
    const unknown = 'zz_unknown_field';
    changes.add(
      _Change(
        path,
        (value) => {...value! as Map<String, Object?>, unknown: 1},
        const UnknownField(unknown),
        'a field that is not known',
        issueAt: [unknown],
      ),
    );
  }
}

/// Adds the changes that break a complete [group] of [object]: remove one key, or give `null` to one key.
///
/// The issue is `Inconsistent` at the key. A key that is required, or a `null` for a key that is not nullable,
/// gives another issue too. Thus the function does not change these keys.
void _group(
  SchemaDescription shape,
  List<String> group,
  Map<String, Object?> object,
  List<Object> path,
  Set<String> required,
  List<_Change> changes,
) {
  if (!group.every(object.containsKey)) return;
  final kind = Inconsistent([...group], 'together');
  final values = group.every((key) => object[key] != null);
  bool nullable(String key) => shape.children[key]?.constraints['nullable'] == true;
  for (final key in group) {
    if (required.contains(key)) continue;
    changes.add(
      _Change(
        path,
        (value) => {...value! as Map<String, Object?>}..remove(key),
        kind,
        'no $key of the group ${group.join(', ')}',
        issueAt: [key],
      ),
    );
    if (values && nullable(key)) {
      changes.add(
        _Change(
          path,
          (value) => {...value! as Map<String, Object?>, key: null},
          kind,
          'null for $key of the group ${group.join(', ')}',
          issueAt: [key],
        ),
      );
    }
  }
}

void _union(
  SchemaDescription shape,
  Map<String, Object?> object,
  List<Object> path,
  Map<String, SchemaDescription> named,
  List<_Change> changes,
) {
  final constraints = shape.constraints;
  final discriminator = constraints['discriminator']! as String;
  final variant = shape.children[object[discriminator]];
  if (constraints['acceptsUnknown'] != true && constraints['tryEach'] != true) {
    changes.add(
      _Change(
        path,
        (value) => {...value! as Map<String, Object?>, discriminator: 'zz_unknown_variant'},
        NotOneOf(shape.children.keys.toList()),
        'a discriminator that is not a variant',
        issueAt: [discriminator],
      ),
    );
  }
  if (variant == null || constraints['keepsFailures'] == true) return;
  _object(variant, {...object}..remove(discriminator), path, named, changes);
}
