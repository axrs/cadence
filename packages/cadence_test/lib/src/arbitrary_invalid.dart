/// Generators of inputs that a schema must refuse, each with the issue that it must give.
library;

import 'dart:convert';
import 'dart:math';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:glados/glados.dart' show Generator, Shrinkable;
import 'package:matcher/expect.dart' show fail;

import 'arbitrary.dart';

part 'invalid_changes.dart';
part 'invalid_object_changes.dart';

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
  final name = description.rules.refName;
  final found = description.children['shape'] ?? named[name];
  if (found == null) return null;
  return _shapeOf(name is String ? {...named, name: found} : named, found);
}

/// Gives the [shape] with the [named] shapes. If the shape has a name, the named shapes include it.
_Shape _shapeOf(Map<String, SchemaDescription> named, SchemaDescription shape) =>
    (shape: shape, named: shape.name == null ? named : {...named, shape.name!: shape});
