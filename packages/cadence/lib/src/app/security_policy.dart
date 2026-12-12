/// The security settings of an app, with a strict default and a relaxed preset for local development.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../socket/socket_limits.dart';
import 'cors.dart';
import 'cross_site.dart';

part 'secure_headers.dart';

/// Where the app runs.
enum Environment {
  /// A server that real callers use. The strict rules apply.
  production,

  /// The computer of a developer.
  local,

  /// The environment that the runtime tells. Core cadence does not know the runtime, so it counts as [production]
  /// until an adapter tells [local].
  fromRuntime;

  /// Returns this environment, or the environment of the [runtime] for [fromRuntime].
  ///
  /// If the runtime does not tell, the result is [production], because it is the safe value.
  Environment resolve({Environment? runtime}) => switch (this) {
    fromRuntime => switch (runtime) {
      null || fromRuntime => production,
      final known => known,
    },
    final known => known,
  };
}

/// The limits of a request. The engine refuses a request that is larger, before the handler runs.
///
/// The limits stop a small request that makes a large amount of work. Each limit has its status:
///
/// | Limit | Status |
/// |---|---|
/// | [uriLength] | `414` |
/// | [headerBytes] | `431` |
/// | [bodyBytes] | `413`. `Endpoint.maxBodyBytes` replaces it for one endpoint. |
/// | [queryParameters], [keysPerObject], [itemsPerList] | `422` with `TooLarge` |
/// | [depth] | `400` with `TooDeep` |
/// | [issues] | The parse stops, and adds `cadence.too_many_issues`. |
/// | [timeouts] | `504` for `Timeouts.request`. `Endpoint.timeouts` replaces each field for one endpoint. |
/// | [inFlight] | `503` with `Retry-After`, before the interceptors and the unit of work. |
/// | [allowDotSegments] | `400` with `Malformed` at the path, for a path with a dot segment such as `..`. |
/// | [sockets] | An `error` message, or a close of the socket. See `SocketLimits`. |
final class RequestLimits {
  /// Makes the limits. Each limit has a default.
  const RequestLimits.standard({
    this.uriLength = 8 * 1024,
    this.headerBytes = 16 * 1024,
    this.bodyBytes = 1024 * 1024,
    this.queryParameters = 100,
    this.depth = 32,
    this.keysPerObject = 256,
    this.itemsPerList = 10000,
    this.issues = 100,
    this.timeouts = .standard,
    this.inFlight,
    this.inFlightRetryAfter = const Duration(seconds: 1),
    this.allowDotSegments = false,
    this.sockets = const SocketLimits(),
  });

  /// The maximum length of the path and the query, in characters of their encoded form.
  final int uriLength;

  /// The maximum size of all headers, in bytes. `Headers.byteLength` gives the size.
  final int headerBytes;

  /// The maximum size of a request body, in bytes, for an endpoint with no `Endpoint.maxBodyBytes`.
  final int bodyBytes;

  /// The maximum number of query parameters. Each value of a repeated parameter counts.
  final int queryParameters;

  /// The maximum depth of the decoded Data of a body. A value in an object or a list is one level deeper.
  final int depth;

  /// The maximum number of keys in an object or a map.
  ///
  /// Each codec also has a limit `maxKeysPerObject`, with the same default, and refuses a larger object first. If you
  /// make this limit larger, make the limit of each codec larger too.
  final int keysPerObject;

  /// The maximum number of items in a list.
  final int itemsPerList;

  /// The maximum number of issues. After this number, the parse stops.
  final int issues;

  /// The time limits of a request, for each field that `Endpoint.timeouts` does not give.
  ///
  /// A `null` field uses the value of `Timeouts.standard`. See [timeoutsOf].
  final Timeouts timeouts;

  /// Gives the time limits of a request to [endpoint]. Each field has a value.
  ///
  /// A field of `Endpoint.timeouts` comes first. Then the field of [timeouts], then the field of
  /// `Timeouts.standard`.
  Timeouts timeoutsOf(Endpoint<Object?> endpoint) => endpoint.timeouts.over(timeouts).over(.standard);

  /// The maximum number of requests in flight in this process, or `null` for no limit. The default is `null`.
  ///
  /// The `is_overloaded` node counts each request that matched a route, from the route to the end of the response.
  /// If the process already has this number of requests, the node refuses the request with `503`, `Unavailable` and
  /// `Retry-After` at once. There is no queue. A route with `Route.neverShed`, for example an admin route, is not
  /// counted and is not refused. Each process counts its own requests.
  final int? inFlight;

  /// The value of `Retry-After` for a request that [inFlight] refused. The default is 1 second.
  final Duration inFlightRetryAfter;

  /// Whether the engine accepts a path with a dot segment, for all routes. The default is `false`.
  ///
  /// A dot segment is a segment that has only dots: `.`, `..`, `...` or more. The check also finds an encoded dot
  /// (`%2e`), and a backslash, `%5C` or `%2F` as a separator. If this value is `false`, the `has_dot_segments` node
  /// refuses such a path with `400`, before the interceptors and the handler. A route with `Route.allowDotSegments`
  /// accepts it. If this value is `true`, `App.build` gives a warning.
  ///
  /// When a runtime parses the URI of a request, Dart removes each `.` and `..` segment, also an encoded one. Thus
  /// `/files/../admin` arrives at the engine as `/admin`. The engine sees `...` and more dots, and a dot segment
  /// next to a backslash, `%5C` or `%2F`.
  final bool allowDotSegments;

  /// The limits of the WebSocket connections.
  final SocketLimits sockets;

  @override
  String toString() => 'RequestLimits(uri: $uriLength, headers: $headerBytes, body: $bodyBytes)';
}

/// How much detail a problem shows about an internal issue.
enum ProblemExposure {
  /// A problem shows `cadence.internal` and the request id only. The causes stay in the trace and the logs.
  public,

  /// A problem also shows the causes of an internal issue. Use it only for local development. `App.build` fails if
  /// the environment is [Environment.production].
  internal,
}

/// The security settings of an app.
///
/// The default is [SecurityPolicy.strict], so an app with no security settings is safe. Each setting that is less
/// safe has its own name, and the startup listing shows it. `App.build` fails if a setting is not safe for the
/// [environment].
///
/// ```dart
/// App.build(security: const SecurityPolicy.strict());   // The same as no `security`.
/// App.build(security: const SecurityPolicy.relaxed(environment: Environment.local));
/// ```
final class SecurityPolicy {
  /// The safe settings. This is the default of `App.build`.
  const SecurityPolicy.strict({
    this.headers = const SecureHeaders.api(),
    this.limits = const RequestLimits.standard(),
    this.problems = ProblemExposure.public,
    this.environment = Environment.fromRuntime,
    this.cors,
    this.crossSite = const CrossSiteWrites(),
  }) : relaxed = false;

  /// The settings for local development only. A problem shows the causes of an internal issue, and no response
  /// gets `Strict-Transport-Security`.
  ///
  /// `App.build` writes a warning on each start. If the environment is [Environment.production], `App.build`
  /// fails. Core cadence counts [Environment.fromRuntime] as production, so give [Environment.local] if the
  /// adapter does not tell the environment.
  const SecurityPolicy.relaxed({
    this.environment = Environment.fromRuntime,
    this.cors,
    this.crossSite = const CrossSiteWrites(),
  }) : headers = const SecureHeaders.api(hsts: false),
       limits = const RequestLimits.standard(),
       problems = ProblemExposure.internal,
       relaxed = true;

  const SecurityPolicy._({
    required this.headers,
    required this.limits,
    required this.problems,
    required this.environment,
    required this.relaxed,
    required this.cors,
    required this.crossSite,
  });

  /// The security headers of each response.
  final SecureHeaders headers;

  /// The limits of each request.
  final RequestLimits limits;

  /// How much detail a problem shows about an internal issue.
  final ProblemExposure problems;

  /// Where the app runs.
  final Environment environment;

  /// Whether the settings come from [SecurityPolicy.relaxed].
  final bool relaxed;

  /// The CORS settings, or `null` for no CORS. The default is `null`.
  final Cors? cors;

  /// The check of a write from another site, for an endpoint that authenticates with a cookie.
  final CrossSiteWrites crossSite;

  /// Returns a copy of these settings with each value that is not `null`.
  SecurityPolicy copyWith({
    SecureHeaders? headers,
    RequestLimits? limits,
    ProblemExposure? problems,
    Environment? environment,
    Cors? cors,
    CrossSiteWrites? crossSite,
  }) => ._(
    headers: headers ?? this.headers,
    limits: limits ?? this.limits,
    problems: problems ?? this.problems,
    environment: environment ?? this.environment,
    relaxed: relaxed,
    cors: cors ?? this.cors,
    crossSite: crossSite ?? this.crossSite,
  );

  @override
  String toString() =>
      'SecurityPolicy.${relaxed ? 'relaxed' : 'strict'}(problems: ${problems.name}, environment: ${environment.name})';
}
