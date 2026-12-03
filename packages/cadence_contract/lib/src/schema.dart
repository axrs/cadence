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
  ;

  /// Returns the coercion for a value from the [source].
  ///
  /// The path, the query, the headers and the cookies are texts, so they use [fromText]. The body uses [strict],
  /// because JSON and CBOR have types. If [textBody] is `true`, the body uses [fromText]. Give `true` for a body that
  /// has only texts, for example a form. A store uses [store]. Each other source uses [strict].
  static Coercion forSource(IssueSource source, {bool textBody = false}) => switch (source) {
    .path || .query || .header || .cookie => fromText,
    .body => textBody ? fromText : strict,
    .store => store,
    .auth || .resource || .upstream || .internal => strict,
  };
}

/// What the engine does when a response payload does not agree with its outgoing contract.
enum OutgoingPolicy {
  /// Send a `500` with a `ContractViolation`. Use this policy in tests and in staging.
  fail,

  /// Send the payload, and write the `ContractViolation` to the log as an error.
  ///
  /// Use this policy only in production, if one bad item must not stop a list endpoint. The caller can get a
  /// payload that does not agree with the contract.
  logAndSend,
}

/// The limits of a parse. The app sets them, and the engine puts them in each [ParseContext].
///
/// The limits stop a small request that makes a large amount of work, for example a list of a million items.
final class ContractPolicy {
  /// Makes the limits. The defaults are the defaults of the app.
  const ContractPolicy({
    this.maxKeysPerObject = 256,
    this.maxItemsPerList = 10000,
    this.maxIssues = 100,
    this.outgoing = OutgoingPolicy.fail,
    this.cursors,
  });

  /// Returns a copy of this policy with the verifier [cursors].
  ContractPolicy withCursors(CursorVerifier? cursors) => .new(
    maxKeysPerObject: maxKeysPerObject,
    maxItemsPerList: maxItemsPerList,
    maxIssues: maxIssues,
    outgoing: outgoing,
    cursors: cursors,
  );

  /// The maximum number of keys in an object or a map. A rule does not parse the values of a larger object.
  final int maxKeysPerObject;

  /// The maximum number of items in a list. A rule does not parse the items of a larger list.
  ///
  /// This limit is a safety limit. Give each `Many` a `maxItems` that is much smaller.
  final int maxItemsPerList;

  /// The maximum number of issues. After this number, the parse stops and adds `TooManyIssues`.
  final int maxIssues;

  /// What the engine does when a response payload does not agree with its outgoing contract. The default is
  /// [OutgoingPolicy.fail].
  final OutgoingPolicy outgoing;

  /// Verifies the cursor of a page, or `null`. The engine gives a verifier for each request. With no verifier,
  /// each cursor is `InvalidCursor`.
  final CursorVerifier? cursors;
}

/// The facts that a parse needs about the value.
final class ParseContext {
  /// Makes a context with the [coercion] and the [policy]. The default coercion is [Coercion.strict].
  ///
  /// If [ignoreUnknownFields] is `true`, a strict `ObjectRule` does not report the keys that it does not read. A
  /// client uses this to read a response of a newer server, which can have more fields.
  const ParseContext({
    this.coercion = Coercion.strict,
    this.policy = const ContractPolicy(),
    this.depth = 0,
    this.ignoreUnknownFields = false,
  }) : row = null;

  /// Makes the context for a row of the store table [table]. The coercion is [Coercion.store].
  ///
  /// A row that does not parse is an error of the app, not of the caller. Thus `Schema.parse` gives one
  /// `ContractViolation` with the direction `row`, and the issues of the row are its causes. The issue is internal,
  /// so the status is 500.
  const ParseContext.row(String table, {this.policy = const ContractPolicy()})
    : coercion = Coercion.store,
      depth = 0,
      ignoreUnknownFields = false,
      row = table;

  /// Makes the context for a value of the request from the [source], with the coercion of `Coercion.forSource`.
  ///
  /// The engine uses this constructor, so the author of a handler does not choose the coercion. The same rule
  /// reads `"7"` in a path, and refuses `"7"` in a JSON body.
  factory ParseContext.forSource(
    IssueSource source, {
    bool textBody = false,
    ContractPolicy policy = const ContractPolicy(),
  }) => ParseContext(
    coercion: Coercion.forSource(source, textBody: textBody),
    policy: policy,
  );

  const ParseContext._({
    required this.coercion,
    required this.policy,
    required this.depth,
    required this.row,
    required this.ignoreUnknownFields,
  });

  /// How a schema reads a value of the wrong type.
  final Coercion coercion;

  /// The limits of the parse.
  final ContractPolicy policy;

  /// The number of recursive levels above the value. Each `Lazy` adds one level.
  final int depth;

  /// The store table of a row, or `null` if the value is not a row.
  final String? row;

  /// Whether a strict `ObjectRule` ignores the keys that it does not read. The default is `false`.
  final bool ignoreUnknownFields;

  /// Returns this context with one more recursive level.
  ParseContext deeper() => ._(
    coercion: coercion,
    policy: policy,
    depth: depth + 1,
    row: row,
    ignoreUnknownFields: ignoreUnknownFields,
  );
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
