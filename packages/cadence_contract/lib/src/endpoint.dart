/// The public description of a route, which a client can share.
library;

import 'access.dart';
import 'api_version.dart';
import 'cache_policy.dart';
import 'contract.dart';
import 'feature_flag.dart';
import 'field_selection.dart';
import 'http_method.dart';
import 'idempotency.dart';
import 'issue_kind.dart';
import 'outgoing_page.dart';
import 'rate_limit.dart';
import 'request/request_contract.dart';
import 'socket_messages.dart';
import 'timeouts.dart';

part 'response_spec.dart';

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
    this.issues = const {},
    this.untested = const {},
    required this.authentication,
    this.access = Access.none,
    this.preconditions = Preconditions.none,
    this.idempotency = Idempotency.none,
    this.maxBodyBytes,
    this.consumes,
    this.description,
    this.tags = const [],
    this.timeouts = Timeouts.none,
    this.versions = Versions.all,
    this.cache = CachePolicy.none,
    this.fields = FieldSelection.none,
    this.flag,
    this.rateLimits = const [],
  }) : socket = null;

  /// Makes the `GET` endpoint [name] for the [path]. Fetches a resource. A `GET` request has no body and
  /// no idempotency key, so this constructor has no parameters for them.
  const Endpoint.get(
    this.path, {
    required this.name,
    required this.incoming,
    required this.responses,
    this.issues = const {},
    this.untested = const {},
    required this.authentication,
    this.access = Access.none,
    this.preconditions = Preconditions.none,
    this.description,
    this.tags = const [],
    this.timeouts = Timeouts.none,
    this.versions = Versions.all,
    this.cache = CachePolicy.none,
    this.fields = FieldSelection.none,
    this.flag,
    this.rateLimits = const [],
  }) : method = HttpMethod.get,
       idempotency = Idempotency.none,
       maxBodyBytes = null,
       consumes = null,
       socket = null;

  /// Makes the `HEAD` endpoint [name] for the [path]. The same as `get`, but the response has no body.
  /// It has no parameters for a body or an idempotency key.
  const Endpoint.head(
    this.path, {
    required this.name,
    required this.incoming,
    required this.responses,
    this.issues = const {},
    this.untested = const {},
    required this.authentication,
    this.access = Access.none,
    this.preconditions = Preconditions.none,
    this.description,
    this.tags = const [],
    this.timeouts = Timeouts.none,
    this.versions = Versions.all,
    this.cache = CachePolicy.none,
    this.fields = FieldSelection.none,
    this.flag,
    this.rateLimits = const [],
  }) : method = HttpMethod.head,
       idempotency = Idempotency.none,
       maxBodyBytes = null,
       consumes = null,
       socket = null;

  /// Makes the `QUERY` endpoint [name] for the [path]. Reads a resource with the query in the body.
  ///
  /// `QUERY` is safe and idempotent, as `GET` is. Thus it has no idempotency key, and this constructor has no
  /// parameter for it. The request has a body, with the limit [maxBodyBytes] and the media types [consumes].
  const Endpoint.query(
    this.path, {
    required this.name,
    required this.incoming,
    required this.responses,
    this.issues = const {},
    this.untested = const {},
    required this.authentication,
    this.access = Access.none,
    this.preconditions = Preconditions.none,
    this.maxBodyBytes,
    this.consumes,
    this.description,
    this.tags = const [],
    this.timeouts = Timeouts.none,
    this.versions = Versions.all,
    this.cache = CachePolicy.none,
    this.fields = FieldSelection.none,
    this.flag,
    this.rateLimits = const [],
  }) : method = HttpMethod.query,
       idempotency = Idempotency.none,
       socket = null;

  /// Makes the `POST` endpoint [name] for the [path]. Makes a resource or starts an action.
  ///
  /// The [idempotency] is required, because `POST` is not idempotent. Use `Idempotency.notApplicable` with a reason
  /// if the endpoint does not need keys.
  const Endpoint.post(
    this.path, {
    required this.name,
    required this.incoming,
    required this.responses,
    this.issues = const {},
    this.untested = const {},
    required this.authentication,
    this.access = Access.none,
    this.preconditions = Preconditions.none,
    required this.idempotency,
    this.maxBodyBytes,
    this.consumes,
    this.description,
    this.tags = const [],
    this.timeouts = Timeouts.none,
    this.versions = Versions.all,
    this.cache = CachePolicy.none,
    this.fields = FieldSelection.none,
    this.flag,
    this.rateLimits = const [],
  }) : method = HttpMethod.post,
       socket = null;

  /// Makes the `PATCH` endpoint [name] for the [path]. Changes a part of a resource. The [idempotency] is required, as for `post`.
  ///
  /// The body is a JSON merge patch (RFC 7396). Read its fields with `ObjectReader.patch`. The default of [consumes]
  /// is [mergePatch]: `application/merge-patch+json` and `application/json`.
  const Endpoint.patch(
    this.path, {
    required this.name,
    required this.incoming,
    required this.responses,
    this.issues = const {},
    this.untested = const {},
    required this.authentication,
    this.access = Access.none,
    this.preconditions = Preconditions.none,
    required this.idempotency,
    this.maxBodyBytes,
    this.consumes = mergePatch,
    this.description,
    this.tags = const [],
    this.timeouts = Timeouts.none,
    this.versions = Versions.all,
    this.cache = CachePolicy.none,
    this.fields = FieldSelection.none,
    this.flag,
    this.rateLimits = const [],
  }) : method = HttpMethod.patch,
       socket = null;

  /// Makes the `PUT` endpoint [name] for the [path]. Replaces a resource.
  ///
  /// The default [preconditions] is [Preconditions.ifMatchRequired], because a client must not replace a version
  /// that it did not see.
  const Endpoint.put(
    this.path, {
    required this.name,
    required this.incoming,
    required this.responses,
    this.issues = const {},
    this.untested = const {},
    required this.authentication,
    this.access = Access.none,
    this.preconditions = Preconditions.ifMatchRequired,
    this.idempotency = Idempotency.none,
    this.maxBodyBytes,
    this.consumes,
    this.description,
    this.tags = const [],
    this.timeouts = Timeouts.none,
    this.versions = Versions.all,
    this.cache = CachePolicy.none,
    this.fields = FieldSelection.none,
    this.flag,
    this.rateLimits = const [],
  }) : method = HttpMethod.put,
       socket = null;

  /// Makes the `DELETE` endpoint [name] for the [path]. Deletes a resource.
  const Endpoint.delete(
    this.path, {
    required this.name,
    required this.incoming,
    required this.responses,
    this.issues = const {},
    this.untested = const {},
    required this.authentication,
    this.access = Access.none,
    this.preconditions = Preconditions.none,
    this.idempotency = Idempotency.none,
    this.maxBodyBytes,
    this.consumes,
    this.description,
    this.tags = const [],
    this.timeouts = Timeouts.none,
    this.versions = Versions.all,
    this.cache = CachePolicy.none,
    this.fields = FieldSelection.none,
    this.flag,
    this.rateLimits = const [],
  }) : method = HttpMethod.delete,
       socket = null;

  /// Makes the WebSocket endpoint [name] for the [path].
  ///
  /// The client opens the socket with a `GET` request that asks for an upgrade. The open goes through the decision
  /// diagram as a normal request. Thus the route, the authentication, the [access], the [rateLimits] and CORS apply.
  /// The [incoming] contract reads the open request. A refused open gets the normal problem response.
  /// An accepted open gets `101`.
  ///
  /// The [messages] give the contracts of the messages in the two directions.
  ///
  /// `Timeouts.request` is the time limit of the open, and of each message and close.
  ///
  /// ```dart
  /// const chat = Endpoint<IncomingOpenChat>.socket(
  ///   '/rooms/:roomId/chat',
  ///   name: 'Chat',
  ///   incoming: IncomingOpenChat.contract,
  ///   messages: chatMessages,
  ///   authentication: Authentication.required,
  /// );
  /// ```
  const Endpoint.socket(
    this.path, {
    required this.name,
    required this.incoming,
    required SocketMessages<Object?, Object?> messages,
    this.issues = const {},
    this.untested = const {},
    required this.authentication,
    this.access = Access.none,
    this.description,
    this.tags = const [],
    this.versions = Versions.all,
    this.flag,
    this.rateLimits = const [],
    this.timeouts = Timeouts.none,
  }) : method = HttpMethod.get,
       responses = socketResponses,
       preconditions = Preconditions.none,
       idempotency = Idempotency.none,
       maxBodyBytes = null,
       consumes = null,
       cache = CachePolicy.none,
       fields = FieldSelection.none,
       socket = messages;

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

  /// The domain and gate issue kinds that the endpoint can return, by their `IssueInfo`.
  ///
  /// Each kind is in the documents under its own status. Do not list the issues that the declaration gives. The
  /// framework adds them. Examples are the validation issues of the incoming contract, and `401` for an endpoint
  /// that needs authentication.
  ///
  /// ```dart
  /// issues: {SkuTaken.info, UnknownSupplier.info, Forbidden.info},
  /// ```
  final Set<IssueInfo> issues;

  /// The kinds of [issues] that no test of the app gives, each with the reason.
  ///
  /// The strict `MkApp` records the issue kinds that the tests give. `cadence check --issues` reports each kind in
  /// [issues] that no test gives. Add a kind here only if a test cannot give it, and write the reason.
  ///
  /// ```dart
  /// untested: {SupplierTimeout.info: 'The fake supplier does not time out.'},
  /// ```
  ///
  /// This field is not in the OpenAPI document or in the contract snapshot.
  final Map<IssueInfo, String> untested;

  /// Whether the caller must be authenticated. There is no default.
  final Authentication authentication;

  /// The scopes, the credentials and the other access metadata.
  final Access access;

  /// The conditional headers that a request must have.
  final Preconditions preconditions;

  /// The rate limits of the endpoint. The engine adds them to the limits of the app.
  ///
  /// If the list has `RateLimit.exempt`, the limits of the app do not apply to the endpoint.
  final List<RateLimit> rateLimits;

  /// What the endpoint declares about idempotency keys.
  final Idempotency idempotency;

  /// The maximum size of the body in bytes, or `null` for the limit of the app. A larger body is `413`.
  final int? maxBodyBytes;

  /// The time limits of the endpoint. A `null` field uses the limit of the app, `RequestLimits.timeouts`.
  ///
  /// If the time of [Timeouts.request] passes, the response is `504` with `DeadlineExceeded`. A deadline of the
  /// runtime that comes first replaces this limit.
  final Timeouts timeouts;

  /// The API versions that the endpoint serves. The default is [Versions.all].
  ///
  /// Two endpoints can have the same method and path if their versions do not overlap.
  final Versions versions;

  /// How a cache can keep the successful responses. The default is [CachePolicy.none].
  final CachePolicy cache;

  /// The paths of the Data of a response that a client can select with `?fields=`. The default is
  /// [FieldSelection.none]: the response is always whole.
  final FieldSelection fields;

  /// The feature flag that turns the endpoint on, or `null`. If the flag is off for a request, the endpoint answers
  /// `404`, as a route that is not there.
  final FeatureFlag<bool>? flag;

  /// The contracts of the messages of a socket endpoint, or `null` if the endpoint is not a socket.
  final SocketMessages<Object?, Object?>? socket;

  /// Whether the endpoint is a socket endpoint, from [Endpoint.socket].
  bool get isSocket => socket != null;

  /// The responses of a socket endpoint: `101 Switching Protocols` with no body.
  static const socketResponses = {101: ResponseSpec.empty(name: 'SwitchingProtocols')};

  /// The media types of a JSON merge patch (RFC 7396): `application/merge-patch+json` and `application/json`. They
  /// are the default [consumes] of [Endpoint.patch].
  static const mergePatch = {'application/merge-patch+json', 'application/json'};

  /// The media types of the request bodies that the endpoint accepts, for example `multipart/form-data`, or `null`
  /// for all codecs of the app. Another media type is `415`.
  ///
  /// Each value is a type and a subtype in lower case, with no parameters. The values are texts, so an endpoint
  /// stays `const`.
  final Set<String>? consumes;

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
