/// The base of all schemas: a schema parses Data into a typed value, or gives every issue.
library;

import 'checked.dart';
import 'data.dart';
import 'issue_kind.dart';
import 'issues.dart';
import 'rules/sensitive_field.dart';
import 'rules/wrapped_rules.dart';

/// How a schema reads a value of the wrong type. The engine chooses it from the source of the value.
enum Coercion {
  /// The value must have the correct type. A JSON or CBOR body uses this mode: `"7"` for an `int` is a
  /// `TypeMismatch`.
  strict,

  /// A text can become the correct type. The path, the query, the headers, the cookies and a form use this mode:
  /// `"7"` becomes `7`, and `"true"` becomes `true`.
  fromText,

  /// A value from a store driver is accepted as it is, for example a `DateTime` or a `Uint8List`.
  store,
}

/// The facts that a parse needs about the value: for now, the [coercion].
final class ParseContext {
  /// Makes a context with the [coercion]. The default is [Coercion.strict].
  const ParseContext({this.coercion = Coercion.strict});

  /// How a schema reads a value of the wrong type.
  final Coercion coercion;
}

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
  });

  /// The kind of the schema, for example `string`, `integer`, `list` or `object`.
  final String type;

  /// The rules of the schema, as Data.
  final Map<String, Object?> constraints;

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
  Checked<T> parse(Object? data, {ParseContext context = const ParseContext()}) {
    try {
      return check(data, context);
    } on Object catch (error, stackTrace) {
      return Fail(Issues.single(Unexpected(error, stackTrace)));
    }
  }

  /// Parses [data] in the [context]. A subclass implements this method. Call [parse] instead.
  ///
  /// Collect every issue. To parse a part of [data], call [parse] on the schema of the part, and add the key or
  /// the index of the part to the paths of its issues with `Issues.prefixed`.
  Checked<T> check(Object? data, ParseContext context);

  /// Returns the structural description of this schema.
  SchemaDescription describe();

  /// Returns a rule that parses like this schema, and does not keep the received value in an issue.
  ///
  /// This method is the same as `SensitiveField(this)`. Use `SensitiveField` in a `const` rule.
  SensitiveField<T> sensitive() => SensitiveField(this);

  /// Returns a rule that parses like this schema, and also accepts `null`.
  ///
  /// This method is the same as `Nullable(this)`. Use `Nullable` in a `const` rule.
  Nullable<T> nullable() => Nullable(this);

  /// Returns a rule that parses like this schema, and then changes the value with [convert].
  ///
  /// This method is the same as `Mapped(this, convert)`. Use `Mapped` in a `const` rule.
  Mapped<T, R> map<R>(R Function(T value) convert) => Mapped(this, convert);

  /// Returns a rule that parses like this schema, and then examines the value with [test].
  ///
  /// If [test] gives `false`, the issue has the kind that [issue] makes. This method is the same as
  /// `Refined(this, test, issue)`. Use `Refined` in a `const` rule.
  Refined<T> refine(bool Function(T value) test, IssueKind Function(T value) issue) => Refined(this, test, issue);
}
