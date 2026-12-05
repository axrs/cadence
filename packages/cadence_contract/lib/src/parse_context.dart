part of 'schema.dart';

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
