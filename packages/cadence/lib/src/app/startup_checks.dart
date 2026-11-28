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
      final limits = security.limits;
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
      if (limits.allowDotSegments) {
        startup.setting(
          'security.limits',
          const Inconsistent(['security', 'limits', 'allowDotSegments'], 'dot_segments_allowed'),
          'RequestLimits.allowDotSegments is true: each route accepts a path with a dot segment, for example "..". '
              'Give Route.allowDotSegments to the routes that need it.',
          severity: .warning,
        );
      }
      for (final origin in security.crossSite.origins) {
        if (!const Cors.allow(origins: {}).isValidOrigin(origin)) {
          startup.setting(
            'security.crossSite',
            const InvalidFormat(.uri),
            'the origin $origin is not a scheme, a host and an optional port, for example https://shop.example.',
          );
        }
      }
      for (final name in security.crossSite.exempt.difference({for (final route in routes) route.endpoint.name})) {
        startup.setting(
          'security.crossSite',
          NotFound('endpoint', id: name),
          'the exempt endpoint $name is not a route of the app.',
        );
      }
      if (security.cors case final cors?) {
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
      final production = security.environment.resolve() == .production;
      if (security.relaxed) {
        if (production) {
          startup.setting(
            'security',
            const Inconsistent(['security', 'environment'], 'relaxed_in_production'),
            'SecurityPolicy.relaxed() is for local development, and the environment is production. Give '
                'Environment.local, or use SecurityPolicy.strict().',
          );
        } else {
          startup.setting(
            'security',
            const Inconsistent(['security'], 'relaxed'),
            'SecurityPolicy.relaxed() is on: problems show internal detail. Do not use it in production.',
            severity: .warning,
          );
        }
      } else if (security.problems == .internal && production) {
        startup.setting(
          'security',
          const Inconsistent(['security.problems', 'environment'], 'internal_problems_in_production'),
          'ProblemExposure.internal shows internal detail in each 500, and the environment is production.',
        );
      }
    });

/// Gives an issue if [namespace] is not correct, or if it makes two codes the same.
///
/// A code of the framework in the namespace, for example `shop.not_found`, must not be the code of a domain kind
/// that a route declares.
List<Issue> _checkNamespace<D>(String namespace, List<Route<Object?, D>> routes) => collectStartupIssues((startup) {
  if (!Problem.namespacePattern.hasMatch(namespace)) {
    startup.setting(
      'namespace',
      const Inconsistent(['namespace'], 'invalidNamespace'),
      'the namespace "$namespace" is not correct. Use a lowercase letter, then lowercase letters, digits or _.',
    );
    return;
  }
  final infos = routes.expand((route) => route.endpoint.documentedIssues.values.expand((infos) => infos));
  final codes = <String, Set<String>>{};
  for (final info in infos) {
    (codes[Problem.publicCode(info.code, namespace: namespace)] ??= {}).add(info.code);
  }
  for (final MapEntry(key: public, value: sources) in codes.entries) {
    if (sources.length < 2) continue;
    startup.setting(
      'namespace',
      Inconsistent(['namespace', public], 'namespaceClash'),
      'in the namespace "$namespace", the codes ${(sources.toList()..sort()).join(' and ')} are both $public. '
          'Give the domain kind a different code, or use a different namespace.',
    );
  }
});

/// Gives the issues of the idempotency declaration of [endpoint].
List<Issue> _checkDeclaration(
  Endpoint<Object?> endpoint,
  IdempotencyPolicy policy,
  SecurityPolicy security, {
  required bool hasStore,
  required bool hasWork,
}) => collectStartupIssues((startup) {
  final declaration = endpoint.idempotency;
  if (policy.requireDeclaration &&
      declaration.mode == .none &&
      (endpoint.method == HttpMethod.post || endpoint.method == HttpMethod.patch)) {
    startup.route(
      endpoint.name,
      const Required(),
      'a ${endpoint.method.value} endpoint must declare its idempotency. Give Idempotency.required, '
      'Idempotency.optional, or Idempotency.notApplicable with a reason.',
    );
  }
  if (!declaration.usesKeys) return;
  if (declaration.key is BodyKeySource && endpoint.incoming.body == .none) {
    startup.route(
      endpoint.name,
      const Inconsistent(['incoming.body', 'idempotency.key'], 'body_key_needs_body'),
      'the idempotency key comes from the body (${declaration.key}), but the endpoint takes no body.',
    );
  }
  if (endpoint.method == HttpMethod.query) {
    startup.route(
      endpoint.name,
      const Inconsistent(['method', 'idempotency'], 'query_takes_no_keys'),
      'a QUERY endpoint is idempotent, so it takes no idempotency keys. Give Idempotency.none.',
    );
  }
  if (!hasWork) {
    startup.route(
      endpoint.name,
      const Inconsistent(['work', 'idempotency'], 'idempotency_needs_work'),
      'the endpoint uses idempotency keys, which need a unit of work, but the app has none. Give App.build a work.',
    );
  }
  if (!hasStore) {
    startup.route(
      endpoint.name,
      const Required(),
      'the endpoint uses idempotency keys, but the app has no store. Give App.build an idempotency function.',
    );
  }
  if (declaration.scope.usesCaller && endpoint.authentication != .required) {
    startup.route(
      endpoint.name,
      const Inconsistent(['authentication', 'idempotency.scope'], 'anonymous_idempotency_needs_scope'),
      'an anonymous caller has no subject, so a key would be shared by all callers. Give the declaration a '
      'scope, for example IdempotencyScope.by(clientIdOf, name: "client_id").',
    );
  }
  final timeout = security.limits.timeoutsOf(endpoint).request!;
  if (policy.lease <= timeout) {
    startup.route(
      endpoint.name,
      const Inconsistent(['idempotency.policy.lease', 'timeout'], 'lease_not_longer_than_timeout'),
      'the lease of a claim (${policy.lease}) must be longer than the timeout of the endpoint ($timeout). If '
      'not, a retry can claim the key while the first request still runs.',
    );
  }
});

/// Gives the issues of the incoming contract of [endpoint]: the path parameters and the text patterns.
List<Issue> _checkIncoming(Endpoint<Object?> endpoint) => [
  ..._checkPathParameters(endpoint),
  ...checkTextPatterns(endpoint),
];

/// Compares the parameters of the path template of [endpoint] with the path values that its incoming contract reads.
///
/// - A path value that the contract reads and the template does not have is an error. Each request then gets `422`.
/// - A parameter of the template that the contract does not read is a warning, if the contract reads other path
///   values. A contract that reads no path value gives no warning: the handler ignores the path on purpose.
///
/// A template that does not parse has its issue from `RouteTable.build`, so this function does nothing for it.
List<Issue> _checkPathParameters(Endpoint<Object?> endpoint) => collectStartupIssues((startup) {
  if (PathTemplate.parse(endpoint.path) case Pass(value: final template)) {
    final read = endpoint.incoming.describe().children['path']?.children.keys.toList() ?? const <String>[];
    final names = template.parameters.isEmpty ? 'no parameters' : 'the parameters ${template.parameters.join(', ')}';
    for (final name in read.where((name) => !template.parameters.contains(name))) {
      startup.route(
        endpoint.name,
        Inconsistent(['path', name], 'path_parameter_not_in_template'),
        'the contract ${endpoint.incoming.name} reads the path value $name, but the template ${endpoint.path} has '
        '$names. Each request gets 422. Use the same name in the template and in the contract.',
      );
    }
    for (final name in read.isEmpty ? const <String>[] : template.parameters.where((name) => !read.contains(name))) {
      startup.route(
        endpoint.name,
        Inconsistent(['path', name], 'path_parameter_not_read'),
        'the template ${endpoint.path} has the parameter $name, but the contract ${endpoint.incoming.name} does not '
        'read it.',
        severity: .warning,
      );
    }
  }
});
