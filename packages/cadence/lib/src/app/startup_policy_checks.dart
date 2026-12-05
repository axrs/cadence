part of 'app.dart';

const _attemptOnRoute = 'the scope attempt is for jobs only. Give a route the scope request or none.';

/// The scopes that a route can have.
const _routeScopes = ['request', 'none'];

/// Gives an issue if [methods] is strict, and the work of [route] writes for a safe method.
///
/// The check accepts a route with no work, and a route with a reason in `Route.writesBecause`.
List<Issue> _checkMethod(
  Route<Object?, Object?> route,
  MethodPolicy methods,
  WorkOptions defaults, {
  required bool hasWork,
}) => collectStartupIssues((startup) {
  if (!methods.readOnlySafeMethods || !hasWork || route.writesBecause != null) return;
  final method = route.endpoint.method;
  if (!MethodPolicy.safeMethods.contains(method)) return;
  final options = (route.work ?? const WorkOptions()).over(defaults);
  if (options.scope == .none || options.readOnly != false) return;
  final from = route.work?.readOnly == false ? 'the route' : 'App.build(workDefaults:)';
  startup.route(
    route.endpoint.name,
    const Inconsistent(['method', 'work.readOnly'], 'safe_method_writes'),
    'a ${method.value} route is safe, so MethodPolicy.strict keeps its work read-only, but $from sets '
    'readOnly: false. Remove it, or give Route.of(writesBecause:) a reason.',
  );
});

/// Gives an issue for each rule of a stream response that [route] breaks.
///
/// A stream is a read: the route must be a `GET`, and its work must be read-only.
List<Issue> _checkStream(Route<Object?, Object?> route, WorkOptions defaults) => collectStartupIssues((startup) {
  final endpoint = route.endpoint;
  if (!endpoint.responses.values.any((spec) => spec.streams)) return;
  if (endpoint.method != HttpMethod.get) {
    startup.route(
      endpoint.name,
      const Inconsistent(['method', 'responses'], 'stream_needs_get'),
      'a stream response is a read, so the route must be a GET, not a ${endpoint.method.value}.',
    );
  }
  if ((route.work ?? const WorkOptions()).over(defaults).readOnly == false) {
    startup.route(
      endpoint.name,
      const Inconsistent(['work.readOnly', 'responses'], 'stream_needs_read_only'),
      'a stream response keeps its work open while the client reads it, so the work must be read-only.',
    );
  }
});

/// The scope of the work of [route]: the scope of the route, of the [defaults], or [WorkScope.request].
WorkScope _scopeOf(Route<Object?, Object?> route, WorkOptions defaults) =>
    (route.work ?? const WorkOptions()).over(defaults).scope ?? .request;

/// Gives the issues of the [security] settings.
///
/// The relaxed settings and the internal problems are errors in production. The relaxed settings give a warning
/// in a different environment, so the start log shows them each time.
List<Issue> _checkSecurity(SecurityPolicy security, List<Route<Object?, Object?>> routes) =>
    collectStartupIssues((startup) {
      _checkRequestLimits(startup, security.limits);
      _checkCrossSite(startup, security.crossSite, routes);
      if (security.cors case final cors?) _checkCors(startup, cors);
      _checkRelaxed(startup, security);
    });

/// Adds the issues of the request [limits]. A limits object that allows dot segments gives a warning.
void _checkRequestLimits(StartupIssues startup, RequestLimits limits) {
  _checkInFlight(startup, limits);
  if (limits.allowDotSegments) {
    startup.setting(
      'security.limits',
      const Inconsistent(['security', 'limits', 'allowDotSegments'], 'dot_segments_allowed'),
      'RequestLimits.allowDotSegments is true: each route accepts a path with a dot segment, for example "..". '
          'Give Route.allowDotSegments to the routes that need it.',
      severity: .warning,
    );
  }
}

/// Adds the issues of the limit of the requests in flight, and of its `Retry-After`.
void _checkInFlight(StartupIssues startup, RequestLimits limits) {
  if (limits.inFlight case final max? when max < 1) {
    startup.setting(
      'security.limits',
      const Inconsistent(['security', 'limits', 'inFlight'], 'invalid_in_flight'),
      'RequestLimits.inFlight is $max, but it must be 1 or more. Give null for no limit.',
    );
  }
  if (limits.inFlightRetryAfter <= .zero) {
    startup.setting(
      'security.limits',
      const Inconsistent(['security', 'limits', 'inFlightRetryAfter'], 'invalid_in_flight'),
      'RequestLimits.inFlightRetryAfter is ${limits.inFlightRetryAfter}, but it must be longer than 0.',
    );
  }
}

/// Adds an issue for each origin of [crossSite] that is not correct, and for each exempt endpoint that is not a
/// route of the app.
void _checkCrossSite(StartupIssues startup, CrossSiteWrites crossSite, List<Route<Object?, Object?>> routes) {
  for (final origin in crossSite.origins) {
    if (!const Cors.allow(origins: {}).isValidOrigin(origin)) {
      startup.setting(
        'security.crossSite',
        const InvalidFormat(.uri),
        'the origin $origin is not a scheme, a host and an optional port, for example https://shop.example.',
      );
    }
  }
  for (final name in crossSite.exempt.difference({for (final route in routes) route.endpoint.name})) {
    startup.setting(
      'security.crossSite',
      NotFound('endpoint', id: name),
      'the exempt endpoint $name is not a route of the app.',
    );
  }
}

/// Adds the issues of the [cors] policy: the origin `*` with credentials, and each origin that is not correct.
void _checkCors(StartupIssues startup, Cors cors) {
  if (cors.anyOrigin && cors.credentials) {
    startup.setting(
      'security.cors',
      const Inconsistent(['origins', 'credentials'], 'any_origin_with_credentials'),
      'the origin * with credentials: true lets each web page use the cookies of a user. Name the origins.',
    );
  }
  for (final origin in cors.origins) {
    if (origin != '*' && !cors.isValidOrigin(origin)) {
      startup.setting(
        'security.cors',
        const InvalidFormat(.uri),
        'the origin $origin is not a scheme, a host and an optional port, for example https://shop.example.',
      );
    }
  }
}

/// Adds the issues of the relaxed settings and of the internal problems. Both are errors in production.
void _checkRelaxed(StartupIssues startup, SecurityPolicy security) {
  final production = security.environment.resolve() == .production;
  if (security.relaxed) {
    _addRelaxed(startup, production: production);
  } else if (security.problems == .internal && production) {
    startup.setting(
      'security',
      const Inconsistent(['security.problems', 'environment'], 'internal_problems_in_production'),
      'ProblemExposure.internal shows internal detail in each 500, and the environment is production.',
    );
  }
}

/// Adds the issue of the relaxed settings: an error in [production], else a warning.
void _addRelaxed(StartupIssues startup, {required bool production}) {
  if (production) {
    return startup.setting(
      'security',
      const Inconsistent(['security', 'environment'], 'relaxed_in_production'),
      'SecurityPolicy.relaxed() is for local development, and the environment is production. Give '
          'Environment.local, or use SecurityPolicy.strict().',
    );
  }
  startup.setting(
    'security',
    const Inconsistent(['security'], 'relaxed'),
    'SecurityPolicy.relaxed() is on: problems show internal detail. Do not use it in production.',
    severity: .warning,
  );
}
