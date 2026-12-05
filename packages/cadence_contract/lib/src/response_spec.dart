part of 'endpoint.dart';

/// The response of an endpoint for one status: its contract and its headers.
///
/// An endpoint has one `ResponseSpec` for each success and redirect status. A problem is not a `ResponseSpec`,
/// except for a kind that the handler returns with a status that is not its own.
final class ResponseSpec {
  /// A response with a body that the [contract] makes. The [headers] are the names of the headers that the
  /// response has, in lower case.
  ///
  /// The [name] names the variant in the generated client, for example `RefundPendingApproval`. If it is `null`,
  /// the name is the name of the endpoint and the status, for example `GetProduct200`.
  ///
  /// The [examples] are named bodies, as Data, for example `{'lamp': {'id': 'prd_1', 'name': 'Lamp'}}`. The mock
  /// server of `cadence_test` gives them. The contract must parse each one.
  const ResponseSpec.of(Contract<Object?> this.contract, {this.headers = const {}, this.name, this.examples = const {}})
    : issues = const {},
      versions = const [],
      streams = false;

  /// A response with a body that has a different contract in each API version.
  ///
  /// Each entry gives the first version of a contract. A version uses the contract of the latest entry on or before
  /// it. The engine gives `500` with `ContractViolation` if the payload of the handler has a different contract.
  ///
  /// ```dart
  /// 200: ResponseSpec.byVersion([
  ///   (ApiVersion.major(1), OutgoingProductV1.contract),
  ///   (ApiVersion.major(2), OutgoingProduct.contract),
  /// ]),
  /// ```
  const ResponseSpec.byVersion(this.versions, {this.headers = const {}, this.name})
    : contract = null,
      examples = const {},
      issues = const {},
      streams = false;

  /// A page of the [item] contract, with the `link` header: the body is `OutgoingPage.of(item)`.
  ///
  /// The handler gives `Reply.page`. The engine signs the cursors and writes the `Link` header.
  factory ResponseSpec.page(Contract<Object?> item, {String? name, Map<String, Object?> examples = const {}}) =>
      ResponseSpec.of(OutgoingPage.of(item), headers: const {'link'}, name: name, examples: examples);

  /// A stream of items of the [item] contract, for example NDJSON, a CBOR sequence or CSV.
  ///
  /// The handler gives a `StreamedPayload`. The engine checks each item with the [item] contract when it sends the
  /// item. `App.build` fails if the endpoint is not a `GET`, or if its work is not read-only.
  ///
  /// Each of the [examples] is one item, as Data.
  const ResponseSpec.stream(Contract<Object?> item, {this.name, this.examples = const {}})
    : contract = item,
      headers = const {},
      issues = const {},
      versions = const [],
      streams = true;

  /// A response with no body, for example `204` or `304`.
  const ResponseSpec.empty({this.headers = const {}, this.name})
    : contract = null,
      examples = const {},
      issues = const {},
      versions = const [],
      streams = false;

  /// A problem for [issues] that the handler returns with this status, and not with the status of their kinds.
  ///
  /// Use it only for `Reply.reject(issues, status: …)`. Declare all other issues in `Endpoint.issues`.
  const ResponseSpec.problem({required this.issues})
    : contract = null,
      examples = const {},
      headers = const {},
      name = null,
      versions = const [],
      streams = false;

  /// The contract of the body, or `null` for a response with no body, a problem, or a response by version.
  final Contract<Object?>? contract;

  /// The contract of each version for [ResponseSpec.byVersion], with the first version of each contract. For each
  /// other response, this list is empty.
  final List<(ApiVersion, Contract<Object?>)> versions;

  /// Whether the response has a different contract in each version.
  bool get isByVersion => versions.isNotEmpty;

  /// The contract of the body in the [version], or `null` for a response with no body.
  ///
  /// For [ResponseSpec.byVersion], gives the contract of the latest entry on or before the [version]. If no entry is
  /// on or before the [version], gives `null`.
  Contract<Object?>? contractFor(ApiVersion version) {
    if (!isByVersion) return contract;
    (ApiVersion, Contract<Object?>)? found;
    for (final entry in versions) {
      if (version < entry.$1) continue;
      if (found == null || found.$1 < entry.$1) found = entry;
    }
    return found?.$2;
  }

  /// The names of the headers of the response, in lower case.
  final Set<String> headers;

  /// The name of the variant in the generated client, or `null` for the default name.
  final String? name;

  /// The named examples of the body, as Data. For a stream, each example is one item. It is empty if the response
  /// has no examples.
  final Map<String, Object?> examples;

  /// The issue kinds of a problem response. It is empty if the response is not a problem.
  final Set<IssueInfo> issues;

  /// Whether the response is a problem.
  bool get isProblem => issues.isNotEmpty;

  /// Whether the body is a stream of items. Then [contract] is the contract of each item.
  final bool streams;

  @override
  String toString() => switch ((contract, isProblem)) {
    (final contract?, _) when streams => 'ResponseSpec.stream(${contract.name})',
    (final contract?, _) => 'ResponseSpec.of(${contract.name})',
    _ when isByVersion =>
      'ResponseSpec.byVersion(${versions.map((entry) => '${entry.$1}: ${entry.$2.name}').join(', ')})',
    (null, true) => 'ResponseSpec.problem(${issues.map((info) => info.code).join(', ')})',
    (null, false) => 'ResponseSpec.empty()',
  };
}
