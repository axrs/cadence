/// The base of all schemas: a schema parses Data into a typed value, or gives every issue.
library;

import 'checked.dart';
import 'data.dart';
import 'issue.dart';
import 'issue_kind.dart';
import 'issue_path.dart';
import 'issues.dart';
import 'request/paging.dart';
import 'rules/deprecated_field.dart';
import 'rules/described.dart';
import 'rules/object_rule.dart';
import 'rules/personal_field.dart';
import 'rules/sensitive_field.dart';
import 'rules/wrapped_rules.dart';
import 'schema_constraints.dart';

part 'parse_context.dart';

/// A structural description of a schema.
///
/// The OpenAPI, JSON Schema and CDDL exports read it, and the test generators read it. The contract snapshots
/// compare its [toData] form, so a change of shape is a change of the snapshot.
final class SchemaDescription {
  /// Makes the description of a schema of the [type], for example `string` or `object`.
  ///
  /// The [constraints] are Data, for example `{'minLength': 1}`. The [children] are the descriptions of the parts
  /// of the schema, for example the item of a list or the fields of an object.
  const SchemaDescription(
    this.type, {
    this.constraints = const {},
    this.children = const {},
    this.description,
    this.examples = const [],
    this.name,
  });

  /// The name of the shape, for example `OutgoingProduct`, or `null`. A `Contract` gives its name.
  final String? name;

  /// Returns a copy of this description with the [name].
  SchemaDescription named(String name) => .new(
    type,
    constraints: constraints,
    children: children,
    description: description,
    examples: examples,
    name: name,
  );

  /// Returns a copy of this description with [more] added to the [constraints].
  SchemaDescription constrained(Map<String, Object?> more) => .new(
    type,
    constraints: {...constraints, ...more},
    children: children,
    description: description,
    examples: examples,
    name: name,
  );

  /// The kind of the schema, for example `string`, `integer`, `list` or `object`.
  final String type;

  /// The rules of the schema, as Data.
  final Map<String, Object?> constraints;

  /// The [constraints] with a typed getter for each rule, for example `rules.maxLength`.
  SchemaConstraints get rules => SchemaConstraints(constraints);

  /// The descriptions of the parts of the schema, by name.
  final Map<String, SchemaDescription> children;

  /// A description for people, or `null`.
  final String? description;

  /// Examples of correct values, as Data.
  final List<Object?> examples;

  /// The description as Data. Keys without a value are not in the map.
  ///
  /// [Data.debug] of this form is stable, so a snapshot can compare it.
  Map<String, Object?> toData() => {
    'name': ?name,
    'type': type,
    if (constraints.isNotEmpty) 'constraints': constraints,
    if (children.isNotEmpty) 'children': {for (final MapEntry(:key, :value) in children.entries) key: value.toData()},
    'description': ?description,
    if (examples.isNotEmpty) 'examples': examples,
  };

  @override
  bool operator ==(Object other) => other is SchemaDescription && Data.equals(other.toData(), toData());

  @override
  int get hashCode => Data.hash(toData());

  @override
  String toString() => Data.debug(toData());
}

/// A rule that parses Data into a value of the type [T].
///
/// A schema collects every issue that it can find before it returns. It does not stop at the first issue. The
/// paths of the issues are relative to the value. The reader of the request puts them under their source.
///
/// To make a schema, extend this class and implement [check] and [describe]. Make the schema `const` if you can,
/// because an annotation can use only a `const` schema.
abstract base class Schema<T> {
  /// Makes a schema.
  const Schema();

  /// Parses [data] into a value of the type [T], or gives all issues.
  ///
  /// This method does not throw. If [check] throws, the result is a [Fail] with an `Unexpected` issue.
  ///
  /// If the context is for a row, a `Fail` has one `ContractViolation` with the issues of the row as its causes.
  Checked<T> parse(Object? data, {ParseContext context = const ParseContext()}) {
    if (context.row case final table?) {
      final inner = ParseContext._(
        coercion: context.coercion,
        policy: context.policy,
        depth: context.depth,
        row: null,
        ignoreUnknownFields: context.ignoreUnknownFields,
      );
      return parse(data, context: inner).mapIssues(
        (issues) => Issues.of(Issue(ContractViolation(table, direction: .row), causes: issues)),
      );
    }
    try {
      return check(context, data);
    } on Object catch (error, stackTrace) {
      return Fail(Issues.single(Unexpected(error, stackTrace)));
    }
  }

  /// Parses [data] in the [context]. A subclass implements this method. Call [parse] instead.
  ///
  /// Collect every issue. To parse a part of [data], call [parse] on the schema of the part. Then add the key or the
  /// index of the part to the paths of its issues with `Issues.prefixed`.
  ///
  /// If [data] does not agree with the schema, give a `Fail` with every issue.
  Checked<T> check(ParseContext context, Object? data);

  /// Returns the structural description of this schema.
  SchemaDescription describe();

  /// Returns a rule that parses like this schema, and does not keep the received value in an issue.
  ///
  /// This method is the same as `SensitiveField(this)`. Use `SensitiveField` in a `const` rule.
  SensitiveField<T> sensitive() => .new(this);

  /// Returns a rule that parses like this schema, and marks the field as personal data.
  ///
  /// This method is the same as `PersonalField(this)`. Use `PersonalField` in a `const` rule.
  PersonalField<T> personal() => .new(this);

  /// Returns a rule that parses like this schema, and marks the field as deprecated.
  ///
  /// The [since] and [sunset] dates are ISO 8601 texts, for example `2026-12` and `2027-06-01`. This method is the
  /// same as `DeprecatedField(this, since: since, sunset: sunset)`. Use `DeprecatedField` in a `const` rule.
  DeprecatedField<T> deprecated({String? since, String? sunset}) => .new(this, since: since, sunset: sunset);

  /// Returns a rule that parses like this schema, and gives the field a [description] for people.
  ///
  /// This method is the same as `Described(this, description, examples: examples)`. Use `Described` in a `const`
  /// rule.
  Described<T> described(String description, {List<Object?> examples = const []}) =>
      .new(this, description, examples: examples);

  /// Returns a rule that parses like this schema, and also accepts `null`.
  ///
  /// This method is the same as `Nullable(this)`. Use `Nullable` in a `const` rule.
  Nullable<T> nullable() => .new(this);

  /// Returns a rule that parses like this schema, and then changes the value with [convert].
  ///
  /// This method is the same as `Mapped(this, convert)`. Use `Mapped` in a `const` rule.
  Mapped<T, R> map<R>(R Function(T value) convert) => .new(this, convert);

  /// Returns a rule that parses like this schema, and then examines the value with [test].
  ///
  /// If [test] gives `false`, the issue has the kind that [issue] makes. This method is the same as
  /// `Refined(this, test, issue)`. Use `Refined` in a `const` rule.
  Refined<T> refine(bool Function(T value) test, IssueKind Function(T value) issue) => .new(this, test, issue);

  /// Returns a rule for an object that [builder] reads. This method is the same as `ObjectRule(builder)`.
  static ObjectRule<T> object<T>(ObjectBuilder<T> builder) => .new(builder);
}
