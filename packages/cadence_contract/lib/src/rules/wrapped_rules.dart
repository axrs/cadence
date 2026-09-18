/// The rules that wrap another rule: `Nullable`, `Mapped` and `Refined`.
library;

import '../checked.dart';
import '../issue.dart';
import '../issue_kind.dart';
import '../issues.dart';
import '../schema.dart';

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
  Checked<T?> check(Object? data, ParseContext context) =>
      data == null ? const Pass(null) : schema.parse(data, context: context);

  /// Returns the description of [schema] with the constraint `nullable: true`.
  @override
  SchemaDescription describe() {
    final inner = schema.describe();
    return SchemaDescription(
      inner.type,
      constraints: {...inner.constraints, 'nullable': true},
      children: inner.children,
      description: inner.description,
      examples: inner.examples,
    );
  }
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
  Checked<B> check(Object? data, ParseContext context) => schema.parse(data, context: context).map(convert);

  @override
  SchemaDescription describe() => schema.describe();
}

/// A rule that parses with [schema], and then examines the value with [test].
///
/// If [test] gives `false`, the result is a `Fail` with the kind that [issue] makes. The issue records the received
/// value. The rule examines the value only if [schema] passes.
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
  Checked<T> check(Object? data, ParseContext context) => schema
      .parse(data, context: context)
      .andThen(
        (value) => test(value) ? Pass(value) : Fail(Issues.of(Issue(issue(value), received: Recorded(data)))),
      );

  @override
  SchemaDescription describe() => schema.describe();
}
