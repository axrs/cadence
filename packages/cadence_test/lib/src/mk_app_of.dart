part of 'mk_app.dart';

/// Makes the app with `App.build`. [MkApp.new] and [MkApp.of] use this method.
///
/// The [operations] function, the [unbound] function and the [sockets] have the same meaning as in `App.build`. If
/// there is no [observability], the test app keeps its log lines in [MkApp.logs], with the redaction and the log
/// settings of [from], the observability of the real app.
MkApp<T> _make<T>({
  required List<Route<Object?, T>> routes,
  required T deps,
  required VersionPolicy versions,
  required Authenticator<T>? authenticator,
  required UnitOfWork<T, T>? work,
  required WorkOptions workDefaults,
  required CommitWhen? commitWhen,
  required IdempotencyKeys<T> idempotency,
  required EffectHandling<T> effects,
  required Jobs<T> jobs,
  required MkClock? clock,
  required CodecRegistry? codecs,
  required SystemPolicy system,
  required PagingPolicy paging,
  required SecurityPolicy security,
  required OutgoingPolicy outgoing,
  required Languages languages,
  required Observability? observability,
  required List<Interceptor<T>> interceptors,
  required MkRateLimits? rateLimits,
  required AfterResponseMode afterResponse,
  required bool strict,
  required IssueCoverage? coverage,
  required String namespace,
  required FlagSource? flags,
  required OperationStore Function(T deps)? operations,
  required Sockets sockets,
  T Function(T root)? unbound,
  Observability? from,
}) {
  final logs = MkLogger();
  final usesKeys = routes.any((route) => route.endpoint.idempotency.usesKeys);
  final store = idempotency.store?.call(deps) ?? (usesKeys ? FakeIdempotencyStore() : null);
  final hasJobs = jobs.registry.jobs.isNotEmpty;
  final usesOutbox = hasJobs || effects.registry.routes.any((route) => route.delivery == .outbox);
  final time = clock ?? MkClock(DateTime.utc(2026));
  final outboxStore = effects.outbox?.call(deps) ?? (usesOutbox ? FakeOutboxStore(clock: time) : null);
  final limits = rateLimits ?? MkRateLimits();
  final jobStore = _fakeJobStore(jobs.store?.call(deps), time);
  final built = App.build<T, T>(
    routes: routes,
    root: deps,
    versions: versions,
    work: work ?? (usesKeys || usesOutbox ? FakeUnitOfWork<T>() : null),
    workDefaults: workDefaults,
    commitWhen: commitWhen,
    unbound: unbound,
    idempotency: IdempotencyKeys(store: store == null ? null : (_) => store, policy: idempotency.policy),
    effects: _withOutbox(effects, outboxStore),
    jobs: Jobs(registry: jobs.registry, store: hasJobs ? (_) => jobStore : null),
    authenticator: authenticator,
    codecs: codecs,
    system: system,
    paging: paging,
    security: security,
    outgoing: strict ? .fail : outgoing,
    languages: languages,
    observability: observability ?? _observabilityOf(logs, from),
    interceptors: interceptors,
    rateLimits: limits.withClock(time),
    clock: time,
    namespace: namespace,
    flags: flags,
    operations: operations,
    sockets: sockets,
  );
  return switch (built) {
    Pass(:final value) => MkApp._(
      value,
      logs: logs.records,
      idempotency: store,
      outbox: outboxStore,
      jobs: MkJobs(value, store: jobStore, clock: time),
      rateLimits: limits,
      strict: strict,
      afterResponse: afterResponse,
      coverage: strict ? (coverage ?? .shared) : null,
    ),
    Fail(:final issues) => fail('App.build failed with ${issues.length} issue(s):\n${_list(issues)}'),
  };
}

/// Gives the dependencies of the test app from the [app], and the work, the interceptors and the `unbound`
/// function of the test app.
///
/// If the root of the [app] is not a [T], the work and the interceptors get the root of the [app] through a
/// shared `_Roots`.
_TestRoot<T> _testRootOf<R, T>(App<R, T> app, T Function(R root)? unbound) {
  if (unbound == null && app is App<T, T>) {
    final same = app as App<T, T>;
    return (deps: same.root, appWork: same.work, interceptors: same.interceptors, appUnbound: same.unboundOf<T, T>());
  }
  final make =
      unbound ??
      app.unboundOf<R, T>() ??
      fail(
        'MkApp.of: the root of the app is a ${app.root.runtimeType}, not a $T. Give MkApp.of an unbound '
        'function that makes a $T from the root.',
      );
  final roots = _Roots<R>(app.root);
  return (
    deps: make(app.root),
    appWork: _rootWork<R, T>(app.work, roots),
    interceptors: [for (final interceptor in app.interceptors) _RootInterceptor<R, T>(interceptor, roots)],
    appUnbound: null,
  );
}

/// Gives the [work] of an app for a test app, with the root of the app from [roots].
UnitOfWork<T, T>? _rootWork<R, T>(UnitOfWork<R, T>? work, _Roots<R> roots) => switch (work) {
  null => null,
  NoUnitOfWork(:final reason) => UnitOfWork.none(reason: reason),
  final given => _RootWork<R, T>(given, roots),
};

/// Gives the effect handling of the [app] for a test, with the [outbox] of the test.
///
/// `App.build` added the relay job, the route of `EnqueueJob` and the routes of the sockets with the stores of the
/// app. The build of the test app adds them again with the stores of the test, so remove these routes. The handler
/// of the relay job keeps the options of the relay.
EffectHandling<T> _testEffects<R, T>(App<R, T> app, T deps, {required OutboxStore? outbox}) {
  final registry = app.jobRegistry;
  final hasJobs = registry.jobs.isNotEmpty;
  final relay = switch (registry.named(RelayJobOptions.name)?.create(deps)) {
    OutboxRelayHandler(:final options) => options,
    _ => hasJobs ? null : const RelayJobOptions(),
  };
  return EffectHandling(
    registry: EffectRegistry([
      for (final route in app.effectRegistry.routes)
        if (!_builtInEffects.contains(route.name)) route,
    ]),
    outbox: outbox == null ? null : (_) => outbox,
    relay: relay,
    maxEffects: app.maxEffects,
  );
}

/// The names of the effect routes that `App.build` adds.
const _builtInEffects = {EnqueueJob.routeName, SocketSend.routeName, SocketClose.routeName};

/// Gives the [registry] with no relay job. The build of the test app adds the relay job again.
JobRegistry<T> _withoutRelay<T>(JobRegistry<T> registry) => registry.jobs.isEmpty
    ? registry
    : JobRegistry([
        for (final job in registry.jobs)
          if (job.name != RelayJobOptions.name) job,
      ], queues: registry.queues);

/// Gives the rate limits of a test with the rules of the [limits] of an app.
MkRateLimits _testRateLimits(RateLimits limits) => switch (limits.offReason) {
  final reason? => MkRateLimits.none(reason: reason),
  null => MkRateLimits(
    defaults: limits.defaults,
    hooks: limits.hooks,
    onStoreFailure: limits.onStoreFailure,
    apiKeyIdOf: limits.apiKeyIdOf,
  ),
};

/// Gives the job store of a test: the [given] `FakeJobStore`, or a new one. Another store fails the test,
/// because `MkApp.jobs` cannot run its jobs.
FakeJobStore _fakeJobStore(JobStore? given, MkClock time) => switch (given) {
  null => FakeJobStore(now: time.now),
  final FakeJobStore fake => fake,
  final other => fail(
    'MkApp needs a FakeJobStore in jobs.store, so that MkApp.jobs can run the jobs. It got ${other.runtimeType}.',
  ),
};

/// Gives the [effects] with the [outbox] store of the test.
EffectHandling<T> _withOutbox<T>(EffectHandling<T> effects, OutboxStore? outbox) => EffectHandling(
  registry: effects.registry,
  outbox: outbox == null ? null : (_) => outbox,
  relay: effects.relay,
  maxEffects: effects.maxEffects,
);

/// The observability of a test app: the [logs] keep each log line. The redaction, the summary and the log of the
/// bad requests come from [from], the observability of the real app, if there is one.
Observability _observabilityOf(MkLogger logs, Observability? from) => Observability(
  logs: LogPolicy(
    outputs: [logs.output],
    summary: from?.logs.summary ?? true,
    logBadRequests: from?.logs.logBadRequests ?? false,
  ),
  redaction: from?.redaction ?? const Redaction.standard(),
);
