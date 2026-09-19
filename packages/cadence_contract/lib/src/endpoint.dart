/// The public description of a route, which a client can share.
library;

import 'access.dart';
import 'contract.dart';
import 'http_method.dart';
import 'issue_kind.dart';
import 'request/request_contract.dart';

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
  const ResponseSpec.of(Contract<Object?> this.contract, {this.headers = const {}, this.name}) : issues = const {};

  /// A response with no body, for example `204` or `304`.
  const ResponseSpec.empty({this.headers = const {}, this.name}) : contract = null, issues = const {};

  /// A problem for [issues] that the handler returns with this status, and not with the status of their kinds.
  ///
  /// Use it only for `Reply.reject(issues, status: …)`. Declare all other issues in `Endpoint.issues`.
  const ResponseSpec.problem({required this.issues}) : contract = null, headers = const {}, name = null;

  /// The contract of the body, or `null` for a response with no body or a problem.
  final Contract<Object?>? contract;

  /// The names of the headers of the response, in lower case.
  final Set<String> headers;

  /// The name of the variant in the generated client, or `null` for the default name.
  final String? name;

  /// The issue kinds of a problem response. It is empty if the response is not a problem.
  final Set<IssueInfo> issues;

  /// Whether the response is a problem.
  bool get isProblem => issues.isNotEmpty;

  @override
  String toString() => switch ((contract, isProblem)) {
    (final contract?, _) => 'ResponseSpec.of(${contract.name})',
    (null, true) => 'ResponseSpec.problem(${issues.map((info) => info.code).join(', ')})',
    (null, false) => 'ResponseSpec.empty()',
  };
}

/// The public description of a route. A client can use it, because it is in the contracts package.
///
/// The [path] is a template, for example `/products/:productId`. Each parameter starts with `:`.
///
/// Use a method constructor, for example `Endpoint.get`. The path comes first, because people look for it first.
/// Use the general constructor for a different method, or for a method that the code chooses at runtime.
///
/// ```dart
/// const getProduct = Endpoint<IncomingGetProduct>.get(
///   '/products/:productId',
///   name: 'GetProduct',
///   incoming: IncomingGetProduct.contract,
///   authentication: Authentication.none,
///   responses: {200: ResponseSpec.of(OutgoingProduct.contract)},
/// );
/// ```
final class Endpoint<I> {
  /// Makes the endpoint [name] for the [method] and the [path].
  ///
  /// The [incoming] contract reads the request. The [responses] give the response for each success and redirect
  /// status.
  const Endpoint({
    required this.name,
    required this.method,
    required this.path,
    required this.incoming,
    required this.responses,
    required this.authentication,
    this.access = Access.none,
    this.preconditions = Preconditions.none,
    this.description,
    this.tags = const [],
  });

  /// Makes the `GET` endpoint [name] for the [path]. Fetches a resource. A `GET` request has no body.
  const Endpoint.get(
    this.path, {
    required this.name,
    required this.incoming,
    required this.responses,
    required this.authentication,
    this.access = Access.none,
    this.preconditions = Preconditions.none,
    this.description,
    this.tags = const [],
  }) : method = HttpMethod.get;

  /// Makes the `HEAD` endpoint [name] for the [path]. The same as `get`, but the response has no body.
  const Endpoint.head(
    this.path, {
    required this.name,
    required this.incoming,
    required this.responses,
    required this.authentication,
    this.access = Access.none,
    this.preconditions = Preconditions.none,
    this.description,
    this.tags = const [],
  }) : method = HttpMethod.head;

  /// Makes the `POST` endpoint [name] for the [path]. Makes a resource or starts an action.
  const Endpoint.post(
    this.path, {
    required this.name,
    required this.incoming,
    required this.responses,
    required this.authentication,
    this.access = Access.none,
    this.preconditions = Preconditions.none,
    this.description,
    this.tags = const [],
  }) : method = HttpMethod.post;

  /// Makes the `PATCH` endpoint [name] for the [path]. Changes a part of a resource.
  const Endpoint.patch(
    this.path, {
    required this.name,
    required this.incoming,
    required this.responses,
    required this.authentication,
    this.access = Access.none,
    this.preconditions = Preconditions.none,
    this.description,
    this.tags = const [],
  }) : method = HttpMethod.patch;

  /// Makes the `PUT` endpoint [name] for the [path]. Replaces a resource.
  ///
  /// The default [preconditions] is [Preconditions.ifMatchRequired], because a client must not replace a version
  /// that it did not see.
  const Endpoint.put(
    this.path, {
    required this.name,
    required this.incoming,
    required this.responses,
    required this.authentication,
    this.access = Access.none,
    this.preconditions = Preconditions.ifMatchRequired,
    this.description,
    this.tags = const [],
  }) : method = HttpMethod.put;

  /// Makes the `DELETE` endpoint [name] for the [path]. Deletes a resource.
  const Endpoint.delete(
    this.path, {
    required this.name,
    required this.incoming,
    required this.responses,
    required this.authentication,
    this.access = Access.none,
    this.preconditions = Preconditions.none,
    this.description,
    this.tags = const [],
  }) : method = HttpMethod.delete;

  /// The name of the endpoint, for example `GetProduct`. The name is unique in an app.
  final String name;

  /// The HTTP method.
  final HttpMethod method;

  /// The path template, for example `/products/:productId`.
  final String path;

  /// The contract that reads the request.
  final RequestContract<I> incoming;

  /// The response for each success and redirect status.
  final Map<int, ResponseSpec> responses;

  /// Whether the caller must be authenticated. There is no default.
  final Authentication authentication;

  /// The scopes, the credentials and the other access metadata.
  final Access access;

  /// The conditional headers that a request must have.
  final Preconditions preconditions;

  /// A description for people, or `null`.
  final String? description;

  /// The tags that group the endpoint in the documents.
  final List<String> tags;

  /// The names of the parameters of the [path], in their sequence.
  List<String> get pathParameters => [
    for (final segment in path.split('/'))
      if (segment.startsWith(':')) segment.substring(1),
  ];

  /// The route key, for example `GET /products/{productId}`. API Gateway HTTP APIs use this form.
  String get routeKey =>
      '${method.value} ${[
        for (final segment in path.split('/')) segment.startsWith(':') ? '{${segment.substring(1)}}' : segment,
      ].join('/')}';

  @override
  String toString() => 'Endpoint($name, $routeKey)';
}
