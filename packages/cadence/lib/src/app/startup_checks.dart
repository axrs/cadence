part of 'app.dart';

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
    required this.sockets,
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
  final Sockets sockets;

  // Read each function through a method of its group. A direct read throws if Dart inferred `D` wider than the
  // type of the function, for example `Object?` (B2-2).
  late final OutboxStore Function(D deps)? outbox = effects.outboxOf<D>();
  late final JobStore Function(D deps)? jobStore = jobs.storeOf<D>();
  late final IdempotencyStore Function(D deps)? idempotencyStore = idempotency.storeOf<D>();

  late final Checked<RouteTable<D>> table = RouteTable.build(routes);

  /// The effect routes of the app, with the built-in routes.
  ///
  /// If the app has jobs and a job store, the route of `EnqueueJob` is added. If the app has a sender of the sockets,
  /// the routes of `SocketSend` and `SocketClose` are added.
  late final EffectRegistry<D> allEffects = _withBuiltIn(effects.registry);

  EffectRegistry<D> _withBuiltIn(EffectRegistry<D> registry) {
    final (store, sender) = (jobStore, sockets.sender);
    final enqueue = store != null && jobs.registry.jobs.isNotEmpty;
    if (!enqueue && sender == null) return registry;
    return EffectRegistry<D>([
      ...registry.routes,
      if (enqueue) enqueueJobRoute(jobs.registry, store),
      if (sender != null) ...socketEffectRoutes<D>(sender),
    ]);
  }

  /// The jobs of the app, with the job of the outbox relay if the app has one.
  late final JobRegistry<D> jobRegistry = _withRelay(jobs.registry);

  /// Makes the dependencies of a request from the root, or `null` if the root is not a [D] and there is no [unbound].
  late final D Function(R root)? deps = switch ((unbound, root)) {
    (final function?, _) => function,
    (null, D _) => (root) => root as D,
    (null, _) => null,
  };

  late final D Function(R root)? effectDeps = deps ?? workUnbound.$1;

  /// The `unbound` function of [work], and `readable: false` if the app cannot read it.
  ///
  /// If the static type of the root is wider than the root of the [work], a read of `work.unbound` throws a
  /// `TypeError`. Then the function is `null`, and `_policyIssues` gives a startup issue.
  late final (D Function(R root)?, {bool readable}) workUnbound = _unboundOf(work);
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
    ..._workRootIssues(),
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
    ..._socketIssues(),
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
}

/// Reads the `unbound` function of the [work]. If the read fails with a `TypeError`, gives `readable: false`.
///
/// Dart checks the type of the function when the code reads it. The check fails if the root of the [work] is
/// narrower than [R], for example a work of `String` and an app root of `Object?`.
(D Function(R root)?, {bool readable}) _unboundOf<R, D>(UnitOfWork<R, D>? work) {
  try {
    return (work?.unbound, readable: true);
  } on TypeError {
    return (null, readable: false);
  }
}
