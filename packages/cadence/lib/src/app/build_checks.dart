part of 'app.dart';

/// The startup checks of [_Build], one group of settings in each method.
extension _BuildChecks<R, D> on _Build<R, D> {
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

  /// Gives an issue if the unit of work does not take a root of the type [R].
  List<Issue> _workRootIssues() => collectStartupIssues((startup) {
    if (workUnbound.readable) return;
    startup.setting(
      'work',
      const Inconsistent(['root', 'work'], 'workRoot'),
      'the unit of work ${work.runtimeType} does not take a root of the type $R. Give App.build the types of '
          'the work, for example App.build<RootOfTheWork, Deps>.',
    );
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

  /// Gives an issue if a socket endpoint has no store of the connections, no sender, or a handler that is not a socket
  /// handler.
  List<Issue> _socketIssues() => collectStartupIssues((startup) {
    final sockets = [
      for (final route in routes)
        if (route.endpoint.isSocket) route,
    ];
    if (sockets.isEmpty) return;
    for (final (name, missing, text) in [
      ('store', this.sockets.store == null, 'no store of the connections. Give Sockets a store.'),
      (
        'sender',
        this.sockets.sender == null,
        'nothing sends the messages. Give Sockets a sender, such as LocalSockets.',
      ),
    ]) {
      if (missing) startup.setting('sockets.$name', const Required(), 'the app has socket endpoints, but $text');
    }
    sockets.where((route) => route.isFunction).forEach((route) => _socketOnAction(startup, route));
  });

  void _socketOnAction(StartupIssues startup, Route<Object?, D> route) => startup.route(
    route.endpoint.name,
    const Inconsistent(['socket', 'handler'], 'socket_on_action'),
    'the endpoint is a socket, but Route.handle makes an action. Use a SocketHandler with Route.of.',
  );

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
    if (workUnbound.$1 == null && deps == null) {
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
