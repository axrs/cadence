/// Correct samples of a schema, made from the description of its rules.
///
/// The sampler has no dependency. A test, a mock server or a client can use it with no test framework.
library;

import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'checked.dart';
import 'contract.dart';
import 'data.dart';
import 'issue.dart';
import 'issue_kind.dart';
import 'issue_path.dart';
import 'issues.dart';
import 'schema.dart';
import 'schema_constraints.dart';

part 'sample_run.dart';

/// A sampler makes Data that agrees with the description of a schema.
///
/// The Data is the wire form, for example a text for a timestamp. Each value obeys the constraints of the
/// description. A test that the description does not show, for example a `Refine` rule, can refuse it. Thus
/// [value] parses each sample and tries again.
final class Sampler {
  /// Makes a sampler that takes its choices from [random].
  ///
  /// For a recursive rule, use [shapes]. Give the rule of each `Lazy` name that is not in the description.
  Sampler(this.random, {Map<String, Schema<Object?>> shapes = const {}})
    : _shapes = {for (final MapEntry(:key, :value) in shapes.entries) key: value.describe()};

  /// The number of tries to make a value that the schema accepts.
  static const tries = 100;

  /// The maximum number of items in a list or of keys in a map, if the rule has no maximum.
  static const maxItems = 8;

  /// The default limit of the length of lists, maps and texts.
  static const _defaultSize = 10;

  /// The source of the choices of this sampler.
  final Random random;

  final Map<String, SchemaDescription> _shapes;

  /// Gives a value that [schema] accepts, from its [description]. Parse with [context].
  ///
  /// The [size] limits the length of lists, maps and texts. If no sample passes the parse in [tries] tries, the
  /// result is a `Fail` with `NoSample`. This method does not throw.
  Checked<T> value<T>(
    Schema<T> schema,
    SchemaDescription description, {
    ParseContext context = const ParseContext(),
    int size = _defaultSize,
  }) {
    for (var i = 0; i < tries; i++) {
      switch (data(description, size: size)) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(value: final sample):
          if (schema.parse(sample, context: context) case Pass(:final value)) return Pass(value);
      }
    }
    return Fail(
      Issues.single(
        NoSample(description.name ?? description.type, 'no sample passed the rules in $tries tries'),
        hint: const Because('Give examples to a rule with a test, or make the test less strict.'),
      ),
    );
  }

  /// Gives Data that agrees with [description]. The [size] limits the length of lists, maps and texts.
  ///
  /// If the sampler does not know a rule, the result is a `Fail` with one `NoSample` at the path of each such rule.
  /// This method does not throw.
  Checked<Object?> data(SchemaDescription description, {int size = _defaultSize}) {
    final run = _Run(this, size, named: _shapes, problems: []);
    final sample = run.data(0, .root, description);
    return switch (run.problems) {
      [final first, ...final rest] => Fail(Issues.of(first, rest: rest)),
      _ => Pass(sample),
    };
  }
}

/// The default number of values that `samples` gives.
const _defaultCount = 10;

/// Gives `schema.samples`, a list of values that the schema accepts.
extension SampleSchema<T> on Schema<T> {
  /// Gives [count] values that this schema accepts, from the description of its rules.
  ///
  /// The same [seed] gives the same values. Parse with [context]; the default is a JSON body. For a recursive rule,
  /// use [shapes]. Give the rule of each `Lazy` name that is not in the description.
  ///
  /// If the sampler does not know a rule, the result is a `Fail` with `NoSample` at the path of the rule. The
  /// sampler never gives a value that the schema refuses. This method does not throw.
  Checked<List<T>> samples({
    int count = _defaultCount,
    int seed = 0,
    ParseContext context = const ParseContext(),
    Map<String, Schema<Object?>> shapes = const {},
  }) => _samples(
    Sampler(Random(seed), shapes: shapes),
    context,
    this,
    count: count,
    description: describe(),
  );
}

/// Gives `contract.samples`, a list of values that the schema of a contract accepts.
extension SampleContract<T> on Contract<T> {
  /// Gives [count] values that the schema of this contract accepts. See `SampleSchema.samples`.
  ///
  /// The description has the name of the contract, so a `Lazy` reference to that name needs no `shapes`.
  ///
  /// If the sampler does not know a rule, or no sample passes the parse, gives a `Fail` with `NoSample`.
  Checked<List<T>> samples({int count = _defaultCount, int seed = 0, ParseContext context = const ParseContext()}) =>
      _samples(Sampler(Random(seed)), context, schema, count: count, description: describe());
}

Checked<List<T>> _samples<T>(
  Sampler sampler,
  ParseContext context,
  Schema<T> schema, {
  required int count,
  required SchemaDescription description,
}) {
  final values = <T>[];
  for (var i = 0; i < count; i++) {
    switch (sampler.value(schema, description, context: context)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        values.add(value);
    }
  }
  return Pass(values);
}
