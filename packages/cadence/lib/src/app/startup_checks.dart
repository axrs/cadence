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
  for (final MapEntry(key: public, value: sources) in _publicCodes(namespace, routes).entries) {
    if (sources.length < 2) continue;
    startup.setting(
      'namespace',
      Inconsistent(['namespace', public], 'namespaceClash'),
      'in the namespace "$namespace", the codes ${(sources.toList()..sort()).join(' and ')} are both $public. '
          'Give the domain kind a different code, or use a different namespace.',
    );
  }
});

/// Gives the codes of the issues that the [routes] document, for each public code in the [namespace].
Map<String, Set<String>> _publicCodes<D>(String namespace, List<Route<Object?, D>> routes) {
  final infos = routes.expand((route) => route.endpoint.documentedIssues.values.expand((infos) => infos));
  final codes = <String, Set<String>>{};
  for (final info in infos) {
    (codes[Problem.publicCode(info.code, namespace: namespace)] ??= {}).add(info.code);
  }
  return codes;
}

/// Gives the issues of the idempotency declaration of [endpoint].
List<Issue> _checkDeclaration(
  Endpoint<Object?> endpoint,
  IdempotencyPolicy policy,
  SecurityPolicy security, {
  required bool hasStore,
  required bool hasWork,
}) => collectStartupIssues((startup) {
  void add(IssueKind kind, String reason) => startup.route(endpoint.name, kind, reason);
  final declaration = endpoint.idempotency;
  if (policy.requireDeclaration &&
      declaration.mode == .none &&
      (endpoint.method == HttpMethod.post || endpoint.method == HttpMethod.patch)) {
    add(
      const Required(),
      'a ${endpoint.method.value} endpoint must declare its idempotency. Give Idempotency.required, '
      'Idempotency.optional, or Idempotency.notApplicable with a reason.',
    );
  }
  if (!declaration.usesKeys) return;
  _checkKeySource(endpoint, add);
  _checkKeyNeeds(add, hasStore: hasStore, hasWork: hasWork);
  _checkKeyScope(endpoint, (policy: policy, security: security), add);
});

/// A function that adds a startup issue of the [kind], with the [reason].
typedef _AddIssue = void Function(IssueKind kind, String reason);

/// Adds an issue if the key comes from a body that the [endpoint] does not take, or if the endpoint is a `QUERY`.
void _checkKeySource(Endpoint<Object?> endpoint, _AddIssue add) {
  final declaration = endpoint.idempotency;
  if (declaration.key is BodyKeySource && endpoint.incoming.body == .none) {
    add(
      const Inconsistent(['incoming.body', 'idempotency.key'], 'body_key_needs_body'),
      'the idempotency key comes from the body (${declaration.key}), but the endpoint takes no body.',
    );
  }
  if (endpoint.method == HttpMethod.query) {
    add(
      const Inconsistent(['method', 'idempotency'], 'query_takes_no_keys'),
      'a QUERY endpoint is idempotent, so it takes no idempotency keys. Give Idempotency.none.',
    );
  }
}

/// Adds an issue if the app has no unit of work or no store for the idempotency keys.
void _checkKeyNeeds(_AddIssue add, {required bool hasStore, required bool hasWork}) {
  if (!hasWork) {
    add(
      const Inconsistent(['work', 'idempotency'], 'idempotency_needs_work'),
      'the endpoint uses idempotency keys, which need a unit of work, but the app has none. Give App.build a work.',
    );
  }
  if (!hasStore) {
    add(
      const Required(),
      'the endpoint uses idempotency keys, but the app has no store. Give App.build an idempotency function.',
    );
  }
}

/// Adds an issue if an anonymous caller has no scope for the key. Also adds an issue if the lease of the
/// [settings] is not longer than the timeout of the [endpoint].
void _checkKeyScope(
  Endpoint<Object?> endpoint,
  ({IdempotencyPolicy policy, SecurityPolicy security}) settings,
  _AddIssue add,
) {
  final (:policy, :security) = settings;
  final declaration = endpoint.idempotency;
  if (declaration.scope.usesCaller && endpoint.authentication != .required) {
    add(
      const Inconsistent(['authentication', 'idempotency.scope'], 'anonymous_idempotency_needs_scope'),
      'an anonymous caller has no subject, so a key would be shared by all callers. Give the declaration a '
      'scope, for example IdempotencyScope.by(clientIdOf, name: "client_id").',
    );
  }
  final timeout = security.limits.timeoutsOf(endpoint).request!;
  if (policy.lease <= timeout) {
    add(
      const Inconsistent(['idempotency.policy.lease', 'timeout'], 'lease_not_longer_than_timeout'),
      'the lease of a claim (${policy.lease}) must be longer than the timeout of the endpoint ($timeout). If '
      'not, a retry can claim the key while the first request still runs.',
    );
  }
}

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
    if (read.isNotEmpty) _checkUnread(startup, endpoint, template.parameters.where((name) => !read.contains(name)));
  }
});

/// Adds a warning for each parameter of the template of the [endpoint] that its contract does not read.
void _checkUnread(StartupIssues startup, Endpoint<Object?> endpoint, Iterable<String> unread) {
  for (final name in unread) {
    startup.route(
      endpoint.name,
      Inconsistent(['path', name], 'path_parameter_not_read'),
      'the template ${endpoint.path} has the parameter $name, but the contract ${endpoint.incoming.name} does not '
      'read it.',
      severity: .warning,
    );
  }
}

/// The settings of one call of `App.build`, and the values that the build makes from them.
///
/// Each method gives the issues of one group of startup checks, in the sequence of the checks. The methods do not
/// change the settings.
final class _Build<R, D> {
  _Build({
    required this.routes,
    required this.root,
    required this.work,
    required this.workDefaults,
    required this.unbound,
    required this.effects,
    required this.jobs,
    required this.authenticator,
    required this.codecs,
    required this.versions,
    required this.methods,
    required this.paging,
    required this.rateLimits,
    required this.idempotency,
    required this.security,
    required this.namespace,
  });

  final List<Route<Object?, D>> routes;
  final R root;
  final UnitOfWork<R, D>? work;
  final WorkOptions workDefaults;
  final D Function(R root)? unbound;
  final EffectHandling<D> effects;
  final Jobs<D> jobs;
  final Authenticator<D>? authenticator;
  final CodecRegistry? codecs;
  final VersionPolicy versions;
  final MethodPolicy methods;
  final PagingPolicy paging;
  final RateLimits rateLimits;
  final IdempotencyKeys<D> idempotency;
  final SecurityPolicy security;
  final String namespace;

  // Read each function through a method of its group. A direct read throws if Dart inferred `D` wider than the
  // type of the function, for example `Object?` (B2-2).
  late final OutboxStore Function(D deps)? outbox = effects.outboxOf<D>();
  late final JobStore Function(D deps)? jobStore = jobs.storeOf<D>();
  late final IdempotencyStore Function(D deps)? idempotencyStore = idempotency.storeOf<D>();

  late final Checked<RouteTable<D>> table = RouteTable.build(routes);

  /// The effect routes of the app. If the app has jobs and a job store, the built-in route of `EnqueueJob` is added.
  late final EffectRegistry<D> allEffects = switch (jobStore) {
    final store? when jobs.registry.jobs.isNotEmpty => EffectRegistry<D>([
      ...effects.registry.routes,
      enqueueJobRoute(jobs.registry, store),
    ]),
    _ => effects.registry,
  };

  /// The jobs of the app, with the job of the outbox relay if the app has one.
  late final JobRegistry<D> jobRegistry = _withRelay(jobs.registry);

  /// Makes the dependencies of a request from the root, or `null` if the root is not a [D] and there is no [unbound].
  late final D Function(R root)? deps = switch ((unbound, root)) {
    (final function?, _) => function,
    (null, D _) => (root) => root as D,
    (null, _) => null,
  };

  late final D Function(R root)? effectDeps = deps ?? work?.unbound;
  late final bool hasWork = work != null && work is! NoUnitOfWork;
  late final Authenticator<D> appAuthenticator = authenticator ?? NoAuthenticator<D>();
  late final CodecRegistry registry = codecs ?? CodecRegistry(const [JsonCodec()], fallback: const JsonCodec());

  /// Gives the policy of the contracts: the limits of [security], and the [outgoing] policy.
  ContractPolicy contractsWith(OutgoingPolicy outgoing) => ContractPolicy(
    maxKeysPerObject: security.limits.keysPerObject,
    maxItemsPerList: security.limits.itemsPerList,
    maxIssues: security.limits.issues,
    outgoing: outgoing,
  );

  /// Gives the encoder of the replies, with the codecs of the app and the messages of the [languages].
  ReplyEncoder encoderWith(SystemPolicy system, {required OutgoingPolicy outgoing, required Languages languages}) =>
      ReplyEncoder(
        registry,
        strictAccept: system.strictAccept,
        outgoing: outgoing,
        messages: languages.messages,
        problems: security.problems,
        namespace: namespace,
      );

  /// Gives the issues of all startup checks, in sequence.
  List<Issue> issues() => [
    ..._checkNamespace(namespace, routes),
    ...?table.issuesOrNull,
    ..._analyticsIssues(),
    ..._policyIssues(),
    for (final route in routes) ..._contractIssues(route),
    ..._workIssues(),
    ..._effectDepsIssues(),
    ..._jobIssues(),
    ..._outboxIssues(),
    for (final route in routes) ..._routeIssues(route),
    ...checkRateLimits(rateLimits, routes),
    ..._checkSecurity(security, routes),
    ..._devRouteIssues(),
    ..._codecIssues(),
  ];

  /// Adds the job of the outbox relay to [registry], if the app has a relay, jobs, a job store, an outbox and a work.
  JobRegistry<D> _withRelay(JobRegistry<D> registry) {
    final (options, store, work) = (effects.relay, outbox, this.work);
    if (options == null || registry.jobs.isEmpty || jobStore == null || store == null) return registry;
    if (work == null || work is NoUnitOfWork) return registry;
    final relay = outboxRelayJob<R, D>(root: root, work: work, outbox: store, effects: allEffects, options: options);
    return JobRegistry<D>(
      [...registry.jobs, relay],
      queues: {RelayJobOptions.queue: const QueueOptions(), ...registry.queues},
    );
  }

  /// Gives an issue for each sensitive field of an analytics event.
  List<Issue> _analyticsIssues() => collectStartupIssues((startup) {
    for (final route in allEffects.routes) {
      final described = route.describeAnalytics();
      if (described == null) continue;
      for (final path in AnalyticsPolicy.sensitivePaths(described)) {
        startup.setting(
          'effects',
          Inconsistent([route.name, path], 'analyticsWithoutSensitive'),
          'the analytics event ${route.name} has the sensitive field $path. An analytics event must not have a '
              'sensitive field. Remove the field from the event, or mark it PersonalField.',
        );
      }
    }
  });

  /// Gives the issues of the job store, the paging keys and the versions.
  List<Issue> _policyIssues() => collectStartupIssues((startup) {
    if (jobRegistry.jobs.isNotEmpty && jobStore == null) {
      startup.setting(
        'jobs.store',
        const Required(),
        'the app has jobs, but no job store. Give Jobs a store function.',
      );
    }
    for (final (_, problem) in paging.problems()) {
      startup.setting(
        'paging',
        const TooSmall(Bound(measure: .bytes, limit: PagingPolicy.minKeyBytes)),
        problem,
      );
    }
    for (final problem in versions.problems()) {
      startup.setting('versions', const InvalidFormat(.apiVersion), problem);
    }
  });

  /// Gives the issues of the incoming contract, the preconditions and the versions of [route].
  List<Issue> _contractIssues(Route<Object?, D> route) => collectStartupIssues((startup) {
    startup.addAll(_checkIncoming(route.endpoint));
    // An action has no current representation, so the engine cannot compare `If-Match` for it.
    if (route.isFunction && route.endpoint.preconditions != .none) {
      startup.route(
        route.endpoint.name,
        const Inconsistent(['preconditions', 'handler'], 'preconditions_on_action'),
        'the endpoint has preconditions, but Route.handle makes an action. Use a ResourceHandler with Route.of.',
      );
    }
    final Versions(:from, :until) = route.endpoint.versions;
    if ([?from, ?until].any((version) => version.scheme != versions.scheme)) {
      startup.route(
        route.endpoint.name,
        const InvalidFormat(.apiVersion),
        'the versions ${route.endpoint.versions} are not in the scheme ${versions.scheme.name} of the app.',
      );
    }
  });

  /// Gives a warning if the app has no work, and an issue if a request cannot get its dependencies.
  List<Issue> _workIssues() => collectStartupIssues((startup) {
    if (work == null) {
      startup.setting(
        'work',
        const Required(),
        'no unit of work is set, so requests run with no transaction. Give App.build a work, or give '
            'UnitOfWork.none(reason:) if the app does not need one.',
        severity: .warning,
      );
    }
    if (deps == null && (work == null || work is NoUnitOfWork)) {
      startup.setting(
        'unbound',
        const Required(),
        'the root is a ${root.runtimeType}, not a $D. Give App.build an unbound function that makes a $D.',
      );
    }
  });

  /// Gives an issue if the effect handlers or the job handlers cannot get their dependencies.
  List<Issue> _effectDepsIssues() => collectStartupIssues((startup) {
    if (effectDeps != null) return;
    for (final (handlers, used) in [('effect', allEffects.routes.isNotEmpty), ('job', jobRegistry.jobs.isNotEmpty)]) {
      if (!used) continue;
      startup.setting(
        'unbound',
        const Required(),
        'the $handlers handlers need a $D outside the unit of work, and the root is a ${root.runtimeType}. Give '
            'App.build an unbound function, or give the work one.',
      );
    }
  });

  /// Gives the issues of the jobs, of the scope of [workDefaults] and of the limit of the effects.
  List<Issue> _jobIssues() => collectStartupIssues((startup) {
    for (final (kind, reason) in jobRegistry.problems()) {
      startup.setting('jobs', kind, reason);
    }
    if (workDefaults.scope == .attempt) {
      startup.setting('workDefaults', const NotOneOf(_routeScopes), _attemptOnRoute);
    }
    if (effects.maxEffects < 1) {
      startup.setting(
        'effects.maxEffects',
        const TooSmall(Bound(measure: .items, limit: 1)),
        'the limit of the effects of a request or a job attempt is ${effects.maxEffects}. Give 1 or more.',
      );
    }
  });

  /// Gives an issue if an outbox route has no work or no outbox store.
  List<Issue> _outboxIssues() => collectStartupIssues((startup) {
    if (!allEffects.routes.any((route) => route.delivery == .outbox)) return;
    if (!hasWork) {
      startup.setting(
        'work',
        const Inconsistent(['work', 'effects'], 'outbox_needs_work'),
        'an outbox route adds its effects in the unit of work of the request, but the app has none. Give '
            'App.build a work.',
      );
    }
    if (outbox == null) {
      startup.setting(
        'effects.outbox',
        const Required(),
        'the effects have an outbox route, but the app has no outbox store. Give EffectHandling an outbox function.',
      );
    }
  });

  /// Gives the issues of the work, the method, the stream, the paging, the idempotency and the access of [route].
  List<Issue> _routeIssues(Route<Object?, D> route) => [
    ..._scopeIssues(route),
    ..._checkMethod(route, methods, workDefaults, hasWork: hasWork),
    ..._checkStream(route, workDefaults),
    ...checkPaging(route.endpoint, paging),
    ..._checkDeclaration(
      route.endpoint,
      idempotency.policy,
      security,
      hasStore: idempotencyStore != null,
      hasWork: hasWork,
    ),
    ..._cacheIssues(route),
    ..._authenticatorIssues(route),
  ];

  /// Gives the issues of the scope of the work of [route].
  List<Issue> _scopeIssues(Route<Object?, D> route) => collectStartupIssues((startup) {
    final name = route.endpoint.name;
    if (route.work?.scope == .attempt) startup.route(name, const NotOneOf(_routeScopes), _attemptOnRoute);
    if (!hasWork || _scopeOf(route, workDefaults) != .none) return;
    if (work?.unbound == null && deps == null) {
      startup.route(
        name,
        const Required(),
        'the route has the scope none, but the unit of work has no unbound function, and the root is a '
        '${root.runtimeType}, not a $D. Give the work an unbound function.',
      );
    }
    if (route.endpoint.idempotency.mode case .required || .optional) {
      startup.route(
        name,
        const Inconsistent(['work.scope', 'idempotency'], 'idempotency_needs_work'),
        'the route declares idempotency, which needs a unit of work, but its scope is none.',
      );
    }
  });

  /// Gives an issue if [route] lets a shared cache keep a personal response, or checks access with no caller.
  List<Issue> _cacheIssues(Route<Object?, D> route) => collectStartupIssues((startup) {
    final endpoint = route.endpoint;
    if (endpoint.cache.scope == .public && endpoint.authentication == .required) {
      startup.route(
        endpoint.name,
        const Inconsistent(['cache', 'authentication'], 'public_cache_with_authentication'),
        'the route requires authentication, so its responses are personal, but CachePolicy.public lets a shared '
        'cache keep them. Use CachePolicy.private.',
      );
    }
    final access = endpoint.access;
    if (endpoint.authentication != .required &&
        (access.scopes.isNotEmpty || access.credentials.isNotEmpty || access.freshAuth != null)) {
      startup.route(
        endpoint.name,
        const Inconsistent(['access', 'authentication'], 'access_without_authentication'),
        'the access of the route needs scopes, credential kinds or a fresh authentication, but an anonymous caller '
        'skips these checks. Give the route authentication: .required.',
      );
    }
  });

  /// Gives an issue if [route] requires authentication, and its authenticator is a `NoAuthenticator`.
  List<Issue> _authenticatorIssues(Route<Object?, D> route) => collectStartupIssues((startup) {
    if (route.endpoint.authentication != .required) return;
    if ((route.authenticator ?? appAuthenticator) is! NoAuthenticator) return;
    startup.route(
      route.endpoint.name,
      const AuthenticationRequired(),
      'the route requires authentication, but its authenticator is NoAuthenticator. Give App.build an '
      'authenticator, or give the route one.',
    );
  });

  /// Gives an issue for each dev-only route, if the environment is production.
  List<Issue> _devRouteIssues() => collectStartupIssues((startup) {
    if (security.environment.resolve() != .production) return;
    for (final route in routes.where((route) => route.devOnly)) {
      startup.route(
        route.endpoint.name,
        const Inconsistent(['devOnly', 'environment'], 'dev_route_in_production'),
        'the route is dev-only, and the environment is production. Remove the dev routes, or give '
        'Environment.local.',
      );
    }
  });

  /// Gives an issue for each media type that a route consumes and no codec of the app decodes.
  List<Issue> _codecIssues() => collectStartupIssues((startup) {
    for (final route in routes) {
      for (final type in route.endpoint.consumes ?? const <String>{}) {
        if (registry.forContentType(type) case Fail()) {
          startup.route(
            route.endpoint.name,
            UnsupportedMediaType(type, registry.supported),
            'the route consumes $type, but no codec of the app decodes it.',
          );
        }
      }
    }
  });
}
