/// The rules that wrap another rule: `Nullable`, `Mapped` and `Refined`.
library;

import '../checked.dart';
import '../issue.dart';
import '../issue_kind.dart';
import '../issues.dart';
import '../schema.dart';
import 'rule_support.dart';

/// A rule that accepts `null`, and parses each other value with [schema].
///
/// ```dart
/// static const note = Nullable(TextRule(maxLength: 200));
/// ```
final class Nullable<T> extends Schema<T?> {
  /// Makes a rule that accepts `null` or a value of [schema].
  const Nullable(this.schema);

  /// The rule for a value that is not `null`.
  final Schema<T> schema;

  @override
  Checked<T?> check(ParseContext context, Object? data) =>
      data == null ? const Pass(null) : schema.parse(data, context: context);

  /// Returns the description of [schema] with the constraint `nullable: true`.
  @override
  SchemaDescription describe() => schema.describe().constrained(const {'nullable': true});
}

/// A rule that parses with [schema], and then changes the value with [convert].
///
/// Use it to wrap a value in a type of the app. The value on the wire does not change, so the description is the
/// description of [schema].
///
/// ```dart
/// final productId = ProductRules.id.map(ProductId.new);
/// ```
///
/// Give a function that does not fail. If [convert] throws, the result is a `Fail` with an `Unexpected` issue.
final class Mapped<A, B> extends Schema<B> {
  /// Makes a rule that parses with [schema] and changes the value with [convert].
  const Mapped(this.schema, this.convert);

  /// The rule that parses the value.
  final Schema<A> schema;

  /// The function that changes the parsed value.
  final B Function(A value) convert;

  @override
  Checked<B> check(ParseContext context, Object? data) => schema.parse(data, context: context).map(convert);

  @override
  SchemaDescription describe() => schema.describe();
}

/// A rule that parses with [schema], and then examines the value with [test].
///
/// If [test] gives `false`, the result is a `Fail` with the kind that [issue] makes. The issue records the received
/// value if it is not a map or a list, and not a value of a `SensitiveField`. A map or a list can hold a sensitive
/// field, for example a password and its confirmation, so the issue does not record it. The rule examines the value
/// only if [schema] passes.
///
/// ```dart
/// static const evenQuantity = Refined(Integer(min: 2), isEven, OddQuantity.new);
/// ```
///
/// A test is not visible on the wire, so the description is the description of [schema]. If [test] or [issue]
/// throws, the result is a `Fail` with an `Unexpected` issue.
final class Refined<T> extends Schema<T> {
  /// Makes a rule that parses with [schema] and examines the value with [test].
  const Refined(this.schema, this.test, this.issue);

  /// The rule that parses the value.
  final Schema<T> schema;

  /// Gives `true` if the value is correct.
  final bool Function(T value) test;

  /// Makes the kind of the issue for a value that is not correct.
  final IssueKind Function(T value) issue;

  @override
  Checked<T> check(ParseContext context, Object? data) => schema
      .parse(data, context: context)
      .andThen(
        (value) => test(value) ? Pass(value) : Fail(Issues.of(Issue(issue(value), received: _kept(data)))),
      );

  /// Gives what the issue keeps of the [data].
  Received _kept(Object? data) => keptValue(schema.describe(), data);

  @override
  SchemaDescription describe() => schema.describe();
}

/// A rule for a recursive shape, for example a category that has a list of categories.
///
/// The rule calls [schema] only when it parses a value, so a rule can refer to itself. Each `Lazy` adds one level
/// to the depth of the parse. If the depth is [maxDepth] or more, the issue is `TooDeep`, and the rule does not
/// parse the value.
///
/// ```dart
/// Schema<Category> category() => const CategoryRule(children: Many(Lazy(category, name: 'Category', maxDepth: 8)));
/// ```
///
/// Give each recursive incoming rule a small [maxDepth]. The default is a safety limit only.
final class Lazy<T> extends Schema<T> {
  /// Makes a rule that parses with the rule that [schema] gives.
  ///
  /// The [name] identifies the shape in a description, so that the description does not repeat without end.
  const Lazy(this.schema, {required this.name, this.maxDepth = 32});

  /// Gives the rule of the value.
  final Schema<T> Function() schema;

  /// The name of the shape, for example `Category`.
  final String name;

  /// The maximum number of recursive levels.
  final int maxDepth;

  @override
  Checked<T> check(ParseContext context, Object? data) => context.depth >= maxDepth
      ? Fail(Issues.single(TooDeep(maxDepth)))
      : schema().parse(data, context: context.deeper());

  /// Returns a reference to the shape [name], with the constraint `maxDepth`.
  ///
  /// The first reference in a description has the child `shape`, the description of [schema]. A writer makes a
  /// definition of [name] from it. A reference inside the shape to the same [name] has no child, so the description
  /// does not repeat without end.
  @override
  SchemaDescription describe() {
    final reference = <String, Object?>{'name': name, 'maxDepth': maxDepth};
    if (!_describing.add(name)) return .new('ref', constraints: reference);
    try {
      return .new('ref', constraints: reference, children: {'shape': schema().describe()});
    } finally {
      _describing.remove(name);
    }
  }
}

/// The names of the `Lazy` rules that [Lazy.describe] describes now. The description of a shape is synchronous.
final _describing = <String>{};
