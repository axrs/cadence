/// The app: the routes and the settings of a service, and the entry point for each request.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:cadence_contract/cadence_contract.dart';

import '../auth/authenticator.dart';
import '../auth/identity.dart';
import '../codec/codec.dart';
import '../codec/codec_registry.dart';
import '../codec/json_codec.dart';
import '../effect/analytics.dart';
import '../effect/effect_registry.dart';
import '../effect/effect_settler.dart';
import '../effect/effects.dart';
import '../effect/outbox_store.dart';
import '../flags/flag_source.dart';
import '../handler/api_handler.dart';
import '../handler/lookup.dart';
import '../handler/request_context.dart';
import '../http/accept_header.dart';
import '../http/accept_language.dart';
import '../http/dot_segments.dart';
import '../http/encoded_body.dart';
import '../http/entity_tag.dart';
import '../http/headers.dart';
import '../http/http_date.dart';
import '../http/media_type.dart';
import '../http/query.dart';
import '../http/raw_request.dart';
import '../http/raw_response.dart';
import '../idempotency/idempotency_fingerprint.dart';
import '../idempotency/idempotency_key.dart';
import '../idempotency/idempotency_store.dart';
import '../interceptor/interceptor.dart';
import '../job/enqueue_job.dart';
import '../job/job.dart';
import '../job/job_store.dart';
import '../job/outbox_relay_job.dart';
import '../operation/operation_store.dart';
import '../paging/cursors.dart';
import '../paging/paging_checks.dart';
import '../rate_limit/concurrency_limits.dart';
import '../rate_limit/in_memory_rate_limit_store.dart';
import '../rate_limit/rate_limit_checks.dart';
import '../rate_limit/rate_limit_store.dart';
import '../rate_limit/rate_limits.dart';
import '../reply/byte_ranges.dart';
import '../reply/payload.dart';
import '../reply/reply.dart';
import '../reply/reply_encoder.dart';
import '../reply/selected_fields.dart';
import '../reply/sse_writer.dart';
import '../reply/stream_body.dart';
import '../route/endpoint_issues.dart';
import '../route/path_template.dart';
import '../route/route.dart';
import '../route/route_table.dart';
import '../support/clock.dart';
import '../telemetry/logger.dart';
import '../telemetry/metrics.dart';
import '../telemetry/request_summary.dart';
import '../telemetry/spans.dart';
import '../telemetry/standard_metrics.dart';
import '../trace/decision_trace.dart';
import '../trace/node.dart';
import '../trace/span_context.dart';
import '../trace/trace_facts.dart';
import '../trace/trace_sampling.dart';
import '../trace/trace_store.dart';
import '../version/deprecation.dart';
import '../version/version_policy.dart';
import '../version/version_resolution.dart';
import '../work/settlement.dart';
import '../work/unit_of_work.dart';
import '../work/work_options.dart';
import 'app_groups.dart';
import 'cors.dart';
import 'method_policy.dart';
import 'pattern_checks.dart';
import 'route_listing.dart';
import 'security_policy.dart';
import 'startup_issues.dart';
import 'system_policy.dart';

/// An app whose root and dependencies of one request have the same type [D].
///
/// Most apps with no transaction use this type, for example `Checked<SimpleApp<NotesDeps>>`. It is the same type as
/// `App<D, D>`. `App.build` finds the types from its `root` and its `routes`, so you do not write them.
typedef SimpleApp<D> = App<D, D>;

/// A service with its routes and settings. Every adapter gives each request to [call].
///
/// [R] is the type of the root dependencies, which the app makes one time for each process. [D] is the type of the
/// dependencies of one request. The route factories get a `D`. cadence does not look into `R` or `D`.
final class App<R, D> {
  App._(
    this.root,
    this.work,
    this.workDefaults,
    this.commitWhen,
    this._unbound,
    this.effectRegistry,
    this.jobRegistry,
    this._jobStore,
    this._effectDeps,
    this._table,
    this.authenticator,
    this.codecs,
    this.system,
    this.versions,
    this.idempotencyPolicy,
    this._idempotency,
    this._outbox,
    this.security,
    this.contracts,
    this.warnings,
    this._encoder,
    this.observability,
    this.interceptors,
    this.messages,
    this.languages,
    this.defaultLanguage,
    this.paging,
    this.rateLimits,
    this._rateStore,
    this.clock,
    this.namespace,
    this.flags,
    this.operationsBuilder,
    this.maxEffects,
  ) : _logger = observability.logger();

  /// Makes the app, and does all startup checks.
  ///
  /// If a check finds an error, the result is a `Fail` with the issues of all checks. Each issue tells its route or
  /// its setting (see `StartupIssues`). This method does no I/O, so a tool can make the app with fake
  /// dependencies.
  ///
  /// The parameters are in four groups, by task.
  ///
  /// Each app gives these settings:
  ///
  /// - [routes]: the routes of the app. The build gives a warning for each `TextRule` of an incoming contract
  ///   that has a `pattern` and no `maxLength`.
  /// - [root]: the root dependencies.
  /// - [work]: begins one unit of work for each request with a route, and binds the dependencies of the request to
  ///   it. The work begins after the interceptors and before the authentication. If you do not give it, the build
  ///   gives a warning. Give `UnitOfWork.none(reason:)` if the app has no unit of work on purpose.
  /// - [namespace]: takes the place of `cadence` in the codes of the framework in a problem, for example
  ///   `shop.not_found` for the namespace `shop`. The default is `cadence`, and `cadence create` gives the name of the
  ///   project. The build fails if the namespace is not a lowercase name. The build also fails if a code of
  ///   the framework in the namespace is the code of a domain kind of a route.
  ///
  /// An app with a database or other stores gives these settings:
  ///
  /// - [workDefaults]: the options of the work of each request. `Route.work` replaces each option for one route.
  ///   The scope `WorkScope.attempt` is for jobs only, so the build fails if a route or [workDefaults] uses it. A
  ///   route with the scope `WorkScope.none` gets its dependencies from the `unbound` function of [work], or else
  ///   from [unbound] or [root]. If there is no such function, or the endpoint declares idempotency, the build fails.
  /// - [commitWhen]: decides, in the settle step, if the work of a request commits. A route can replace it. The
  ///   default is `Commit.statusBelow(400)`.
  /// - [unbound]: makes the dependencies of a request from [root], if the app has no [work]. If you do not give it,
  ///   [root] must be a [D], and each request gets [root]. If [root] is not a [D] and there is no [work], the
  ///   build fails.
  /// - [idempotency]: the idempotency store and the policy of the keys. See [IdempotencyKeys].
  /// - [effects]: the routes of the effects, the outbox store and the options of the outbox relay. See
  ///   [EffectHandling].
  /// - [jobs]: the background jobs and the job store. See [Jobs]. If the app has jobs, the build adds the
  ///   built-in outbox route of `EnqueueJob`. Then the app needs a [work], an outbox store and a job store.
  /// - [operations]: gives the store of the long-running operations from the dependencies of a work. A handler that
  ///   calls `ctx.effects.startOperation` needs it. The engine adds the pending operation in the work.
  ///
  /// These settings control the requests and the responses:
  ///
  /// - [authenticator]: finds the caller of each request. A route can replace it. The default is
  ///   [NoAuthenticator]. A route with `Authentication.required` and a [NoAuthenticator] is a startup error.
  /// - [codecs]: the codecs of the app. The default is JSON only.
  /// - [system]: the limits and the checks of the SYSTEM phase.
  /// - [versions]: the API versions of the app, and where a request gives its version. The default is
  ///   `VersionPolicy.single()`: one version, `1`. The build fails if the policy has a problem.
  /// - [methods]: the rules for the HTTP methods. With `MethodPolicy.strict`, the build fails for a route of a safe
  ///   method whose work is not read-only. The default has no rule.
  /// - [paging]: the keys that sign and verify the cursors of the list endpoints. The default has no key, so each
  ///   cursor is `InvalidCursor`. The build fails for a key with less than 32 bytes, and for a route with paging
  ///   if there is no key. The build also checks the sorts and the page response of each route with paging.
  /// - [rateLimits]: the limits of each endpoint, the hooks of the limits, and what to do if the store fails. An
  ///   endpoint adds its own limits, or removes the defaults with `RateLimit.exempt`. The build fails for a hook with
  ///   no function. It also fails for a limit by subject or tenant on an endpoint that does not authenticate the
  ///   caller.
  /// - [security]: the security settings. The default is `SecurityPolicy.strict()`. The build fails if a setting is
  ///   not safe for the environment, and gives a warning for `SecurityPolicy.relaxed()`.
  /// - [outgoing]: what the engine does when a payload does not agree with its outgoing contract. The default is
  ///   `OutgoingPolicy.fail`. The limits of a parse come from `SecurityPolicy.limits`.
  /// - [languages]: the messages of the problems in each language. See [Languages].
  ///
  /// These settings are for operations and tests:
  ///
  /// - [observability]: the logs of the app. The default writes JSON logs to the standard output.
  /// - [interceptors]: the code that runs around the engine for each request with a route. The first interceptor is
  ///   the outer one.
  /// - [clock]: gives the time of each effect that a handler records. The outbox and the job store use this time.
  ///   The default is the clock of the system. A test gives an `MkClock`, so the time of an effect agrees with the
  ///   clock of the relay and of the jobs.
  /// - [flags]: the source of the feature flags. The engine reads a snapshot for each request, and gives it to the
  ///   handler as `ctx.flags`. With no source, each flag has its fallback.
  static Checked<App<R, D>> build<R, D>({
    required List<Route<Object?, D>> routes,
    required R root,
    UnitOfWork<R, D>? work,
    WorkOptions workDefaults = const WorkOptions(),
    CommitWhen? commitWhen,
    D Function(R root)? unbound,
    EffectHandling<D> effects = const EffectHandling(),
    Jobs<D> jobs = const Jobs(),
    Authenticator<D>? authenticator,
    CodecRegistry? codecs,
    SystemPolicy system = const SystemPolicy(),
    VersionPolicy versions = const VersionPolicy.single(),
    MethodPolicy methods = const MethodPolicy(),
    PagingPolicy paging = const PagingPolicy.none(),
    RateLimits rateLimits = const RateLimits(),
    IdempotencyKeys<D> idempotency = const IdempotencyKeys(),
    SecurityPolicy security = const SecurityPolicy.strict(),
    OutgoingPolicy outgoing = .fail,
    Languages languages = const Languages(),
    Observability observability = const Observability.stdout(),
    List<Interceptor<R>> interceptors = const [],
    Clock clock = const Clock.system(),
    String namespace = Problem.defaultNamespace,
    FlagSource? flags,
    OperationStore Function(D deps)? operations,
  }) {
    final startup = StartupIssues();
    // Read each function through a method of its group. A direct read throws if Dart inferred `D` wider than the
    // type of the function, for example `Object?` (B2-2).
    final (outbox, outboxRelay) = (effects.outboxOf<D>(), effects.relay);
    final (jobStore, idempotencyPolicy, idempotencyStore) = (
      jobs.storeOf<D>(),
      idempotency.policy,
      idempotency.storeOf<D>(),
    );
    final (messages, defaultLanguage) = (languages.messages, languages.defaultLanguage);
    var jobRegistry = jobs.registry;
    _checkNamespace(namespace, routes, startup);
    final table = startup.take(RouteTable.build(routes));
    final allEffects = jobRegistry.jobs.isEmpty || jobStore == null
        ? effects.registry
        : EffectRegistry<D>([...effects.registry.routes, enqueueJobRoute(jobRegistry, jobStore)]);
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
    if (outboxRelay != null &&
        jobRegistry.jobs.isNotEmpty &&
        jobStore != null &&
        outbox != null &&
        work != null &&
        work is! NoUnitOfWork) {
      final relay = outboxRelayJob<R, D>(
        root: root,
        work: work,
        outbox: outbox,
        effects: allEffects,
        options: outboxRelay,
      );
      jobRegistry = JobRegistry<D>(
        [...jobRegistry.jobs, relay],
        queues: {RelayJobOptions.queue: const QueueOptions(), ...jobRegistry.queues},
      );
    }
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
    for (final route in routes) {
      _checkIncoming(route.endpoint, startup);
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
    }
    final appAuthenticator = authenticator ?? NoAuthenticator<D>();
    final D Function(R root)? deps = switch ((unbound, root)) {
      (final function?, _) => function,
      (null, D _) => (root) => root as D,
      (null, _) => null,
    };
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
    final effectDeps = deps ?? work?.unbound;
    if (allEffects.routes.isNotEmpty && effectDeps == null) {
      startup.setting(
        'unbound',
        const Required(),
        'the effect handlers need a $D outside the unit of work, and the root is a ${root.runtimeType}. Give '
            'App.build an unbound function, or give the work one.',
      );
    }
    if (jobRegistry.jobs.isNotEmpty && effectDeps == null) {
      startup.setting(
        'unbound',
        const Required(),
        'the job handlers need a $D outside the unit of work, and the root is a ${root.runtimeType}. Give '
            'App.build an unbound function, or give the work one.',
      );
    }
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
    final hasWork = work != null && work is! NoUnitOfWork;
    if (allEffects.routes.any((route) => route.delivery == .outbox)) {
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
    }
    for (final route in routes) {
      final name = route.endpoint.name;
      if (route.work?.scope == .attempt) {
        startup.route(name, const NotOneOf(_routeScopes), _attemptOnRoute);
      }
      if (hasWork && _scopeOf(route, workDefaults) == .none) {
        if (work.unbound == null && deps == null) {
          startup.route(
            name,
            const Required(),
            'the route has the scope none, but the unit of work has no unbound function, and the root is a '
            '${root.runtimeType}, not a $D. Give the work an unbound function.',
          );
        }
        switch (route.endpoint.idempotency.mode) {
          case .required || .optional:
            startup.route(
              name,
              const Inconsistent(['work.scope', 'idempotency'], 'idempotency_needs_work'),
              'the route declares idempotency, which needs a unit of work, but its scope is none.',
            );
          case .none || .notApplicable:
            break;
        }
      }
      _checkMethod(route, methods, workDefaults, startup, hasWork: hasWork);
      _checkStream(route, workDefaults, startup);
      checkPaging(route.endpoint, paging, startup);
      _checkDeclaration(
        route.endpoint,
        idempotencyPolicy,
        security,
        startup,
        hasStore: idempotencyStore != null,
        hasWork: hasWork,
      );
      if (route.endpoint.cache.scope == .public && route.endpoint.authentication == .required) {
        startup.route(
          route.endpoint.name,
          const Inconsistent(['cache', 'authentication'], 'public_cache_with_authentication'),
          'the route requires authentication, so its responses are personal, but CachePolicy.public lets a shared '
          'cache keep them. Use CachePolicy.private.',
        );
      }
      final access = route.endpoint.access;
      if (route.endpoint.authentication != .required &&
          (access.scopes.isNotEmpty || access.credentials.isNotEmpty || access.freshAuth != null)) {
        startup.route(
          route.endpoint.name,
          const Inconsistent(['access', 'authentication'], 'access_without_authentication'),
          'the access of the route needs scopes, credential kinds or a fresh authentication, but an anonymous caller '
          'skips these checks. Give the route authentication: .required.',
        );
      }
      if (route.endpoint.authentication == .required && (route.authenticator ?? appAuthenticator) is NoAuthenticator) {
        startup.route(
          route.endpoint.name,
          const AuthenticationRequired(),
          'the route requires authentication, but its authenticator is NoAuthenticator. Give App.build an '
          'authenticator, or give the route one.',
        );
      }
    }
    checkRateLimits(rateLimits, routes, startup);
    _checkSecurity(security, routes, startup);
    if (security.environment.resolve() == .production) {
      for (final route in routes) {
        if (!route.devOnly) continue;
        startup.route(
          route.endpoint.name,
          const Inconsistent(['devOnly', 'environment'], 'dev_route_in_production'),
          'the route is dev-only, and the environment is production. Remove the dev routes, or give '
          'Environment.local.',
        );
      }
    }
    final registry = codecs ?? CodecRegistry(const [JsonCodec()], fallback: const JsonCodec());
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
    return startup.finish(
      () => App._(
        root,
        work,
        workDefaults,
        commitWhen ?? Commit.statusBelow(400),
        deps,
        allEffects,
        jobRegistry,
        jobStore,
        effectDeps,
        table!,
        appAuthenticator,
        registry,
        system,
        versions,
        idempotencyPolicy,
        idempotencyStore,
        outbox,
        security,
        ContractPolicy(
          maxKeysPerObject: security.limits.keysPerObject,
          maxItemsPerList: security.limits.itemsPerList,
          maxIssues: security.limits.issues,
          outgoing: outgoing,
        ),
        startup.warnings,
        ReplyEncoder(
          registry,
          strictAccept: system.strictAccept,
          outgoing: outgoing,
          messages: messages,
          problems: security.problems,
          namespace: namespace,
        ),
        observability.withNamespace(namespace),
        List.unmodifiable(interceptors),
        messages,
        Map.unmodifiable(languages.others),
        defaultLanguage,
        paging,
        rateLimits,
        rateLimits.store ?? InMemoryRateLimitStore(),
        clock,
        namespace,
        flags,
        operations,
        effects.maxEffects,
      ),
    );
  }

  /// The messages and the titles of the problems in the [defaultLanguage].
  final IssueMessages messages;

  /// The messages of each other language, by its language tag.
  final Map<String, IssueMessages> languages;

  /// The language tag of [messages].
  final String defaultLanguage;

  /// The language tag and the messages that the `Accept-Language` of [request] chooses.
  ///
  /// If the app has no [languages], or the header agrees with no language, the result is the [defaultLanguage].
  ///
  /// The app chooses the language one time for each request, and keeps the result.
  (String, IssueMessages) _languageOf(RawRequest request) {
    if (languages.isEmpty) return (defaultLanguage, messages);
    if (_chosenLanguages[request] case final (String, IssueMessages) chosen) return chosen;
    final tag = chooseLanguage([defaultLanguage, ...languages.keys], request.header('accept-language'));
    final chosen = switch (languages[tag]) {
      final found? => (tag!, found),
      null => (defaultLanguage, messages),
    };
    _chosenLanguages[request] = chosen;
    return chosen;
  }

  /// The language of each request, after the first call of [_languageOf].
  final _chosenLanguages = Expando<(String, IssueMessages)>();

  /// The root dependencies.
  final R root;

  /// The unit of work of each request with a route, or `null` if the app has no unit of work.
  final UnitOfWork<R, D>? work;

  /// Decides if the work of a request commits. `Route.commitWhen` replaces it for one route.
  final CommitWhen commitWhen;

  /// The options of the work of each request. `Route.work` replaces each option for one route.
  final WorkOptions workDefaults;

  static const _attemptOnRoute = 'the scope attempt is for jobs only. Give a route the scope request or none.';

  /// The scopes that a route can have.
  static const _routeScopes = ['request', 'none'];

  /// Adds an issue to [startup] if [methods] is strict, and the work of [route] writes for a safe method.
  ///
  /// The check accepts a route with no work, and a route with a reason in `Route.writesBecause`.
  static void _checkMethod(
    Route<Object?, Object?> route,
    MethodPolicy methods,
    WorkOptions defaults,
    StartupIssues startup, {
    required bool hasWork,
  }) {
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
  }

  /// Adds an issue to [startup] for each rule of a stream response that [route] breaks.
  ///
  /// A stream is a read: the route must be a `GET`, and its work must be read-only.
  static void _checkStream(Route<Object?, Object?> route, WorkOptions defaults, StartupIssues startup) {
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
  }

  /// The scope of the work of [route]: the scope of the route, of the [defaults], or [WorkScope.request].
  static WorkScope _scopeOf(Route<Object?, Object?> route, WorkOptions defaults) =>
      (route.work ?? const WorkOptions()).over(defaults).scope ?? .request;

  /// Whether [route] runs with no work, although the app has a unit of work.
  bool _noWork(Route<Object?, D> route) =>
      work != null && work is! NoUnitOfWork && _scopeOf(route, workDefaults) == .none;

  /// The authenticator of the app. A route can replace it with `Route.authenticator`.
  final Authenticator<D> authenticator;

  /// The codecs of the app.
  final CodecRegistry codecs;

  /// The settings of the SYSTEM phase.
  final SystemPolicy system;

  /// The settings of the idempotency keys.
  final IdempotencyPolicy idempotencyPolicy;

  /// Gives the idempotency store from the dependencies of a request, or `null` if the app has no store.
  final IdempotencyStore Function(D deps)? _idempotency;

  /// Gives the outbox store from the dependencies of a request, or `null` if the app has no store.
  final OutboxStore Function(D deps)? _outbox;

  /// Gives the outbox store from the dependencies of a work, or `null` if the app has no outbox.
  OutboxStore Function(D deps)? get outbox => _outbox;

  /// Makes the dependencies outside a unit of work, or `null` if the app has no way to make them.
  ///
  /// The function comes from `App.build(unbound:)`, from a root that is a [D], or from the `unbound` function of
  /// [work]. The effect handlers and the job handlers with the scope `WorkScope.none` use it.
  // The getter gives the dependencies of the effects of a work with no unit.
  // ignore: match-getter-setter-field-names
  D Function(R root)? get unbound => _effectDeps;

  /// The API versions of the app, and where a request gives its version.
  final VersionPolicy versions;

  /// The security settings.
  final SecurityPolicy security;

  /// Adds the issues of the [security] settings to [startup].
  ///
  /// The relaxed settings and the internal problems are errors in production. The relaxed settings give a warning
  /// in a different environment, so the start log shows them each time.
  static void _checkSecurity(SecurityPolicy security, List<Route<Object?, Object?>> routes, StartupIssues startup) {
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
    final crossSite = security.crossSite;
    for (final origin in crossSite.origins) {
      if (!const Cors.allow(origins: {}).isValidOrigin(origin)) {
        startup.setting(
          'security.crossSite',
          const InvalidFormat(.uri),
          'the origin $origin is not a scheme, a host and an optional port, for example https://shop.example.',
        );
      }
    }
    final names = {for (final route in routes) route.endpoint.name};
    for (final name in crossSite.exempt.difference(names)) {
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
  }

  /// The limits and the rules of the contracts that parse each request. `App.build` makes it from
  /// `SecurityPolicy.limits` and the outgoing policy.
  final ContractPolicy contracts;

  /// The keys and the expiry of the cursors. `App.build(paging:)` gives it.
  final PagingPolicy paging;

  /// The rate limits of the app. `App.build(rateLimits:)` gives them.
  final RateLimits rateLimits;

  /// The store of the rate limits.
  final RateLimitStore _rateStore;

  /// The clock that gives the time of each recorded effect. `App.build(clock:)` gives it.
  final Clock clock;

  /// The source of the feature flags, or `null`. `App.build(flags:)` gives it.
  final FlagSource? flags;

  /// Gives the store of the long-running operations, or `null`. `App.build(operations:)` gives it.
  final OperationStore Function(D deps)? operationsBuilder;

  /// The namespace of the codes of the framework in a problem. `App.build(namespace:)` gives it.
  final String namespace;

  /// Adds an issue to [startup] if [namespace] is not correct, or if it makes two codes the same.
  ///
  /// A code of the framework in the namespace, for example `shop.not_found`, must not be the code of a domain kind
  /// that a route declares.
  static void _checkNamespace<D>(String namespace, List<Route<Object?, D>> routes, StartupIssues startup) {
    if (!Problem.namespacePattern.hasMatch(namespace)) {
      startup.setting(
        'namespace',
        const Inconsistent(['namespace'], 'invalidNamespace'),
        'the namespace "$namespace" is not correct. Use a lowercase letter, then lowercase letters, digits or _.',
      );
      return;
    }
    final codes = <String, Set<String>>{};
    for (final route in routes) {
      for (final infos in route.endpoint.documentedIssues.values) {
        for (final info in infos) {
          (codes[Problem.publicCode(info.code, namespace: namespace)] ??= {}).add(info.code);
        }
      }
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
  }

  /// The rate-limit headers of each request, by the trace of the request.
  final Expando<_RateHeaders> _rates = Expando('rate limit headers');

  /// Whether the request of a trace is a dry run of [explain].
  final Expando<bool> _explaining = Expando('explain');

  /// Whether the engine counted the late rate limits of the request of a trace.
  final Expando<bool> _lateCounted = Expando('late rate limits counted');

  /// The open work of a streamed body, by the trace of the request.
  final Expando<_Held<D>> _held = Expando('held work');

  /// The slots of the `concurrent` rate limits of each request, by the trace of the request.
  final Expando<ConcurrencyLease> _leases = Expando('concurrency leases');

  /// The requests in flight for the `concurrent` rate limits. Each change goes to the gauge
  /// `cadence.rate_limit.in_flight`.
  late final ConcurrencyLimits _concurrency = ConcurrencyLimits(
    onCount: (endpoint, policy, count) =>
        observability.metrics.record(StandardMetrics.inFlightOf(endpoint: endpoint, policy: policy, count: count)),
  );

  /// The number of requests in flight that `RequestLimits.inFlight` counts.
  int _processInFlight = 0;

  /// The codes of the documented issues of each endpoint, by the name of the endpoint.
  late final Map<String, Set<String>> _documentedCodes = {
    for (final route in routes)
      route.endpoint.name: {
        for (final infos in route.endpoint.documentedIssues.values)
          for (final info in infos) info.code,
      },
  };

  /// Each endpoint and code that has a warning for an undeclared issue in the log.
  final _undeclaredWarned = <String>{};

  /// The store for `RateLimitFailure.local`, if [_rateStore] fails.
  final InMemoryRateLimitStore _localRates = InMemoryRateLimitStore();

  /// The warnings of the startup checks. They did not stop the build. Show them in the start log.
  final List<Issue> warnings;

  /// The logs of the app.
  final Observability observability;

  /// The interceptors, in sequence. The first interceptor is the outer one: it runs first and gives the response.
  final List<Interceptor<R>> interceptors;

  final Logger _logger;

  /// The delivery of each type of effect. It has the registry of the `EffectHandling` of `App.build`. If the app
  /// has jobs, it also has the route that adds a job.
  final EffectRegistry<D> effectRegistry;

  /// The maximum number of effects of one request or one job attempt: `EffectHandling.maxEffects`.
  ///
  /// A request with more effects gets `500`, and its work rolls back. `JobRunner.of` uses the same limit.
  final int maxEffects;

  /// The issues of the response if the effects of a request fail the check of the settler.
  ///
  /// The trace keeps the real issues. Too many effects is an error of the app, so the client does not see the limit.
  static final _settleFailed = Issues.single(const Internal());

  /// Settles the effects of each request. The `JobRunner` uses a settler with the same registry and limit.
  late final EffectSettler<D> _settler = .new(effectRegistry, maxEffects: maxEffects);

  /// The background jobs and the options of their queues: the registry of the `Jobs` of `App.build`.
  final JobRegistry<D> jobRegistry;

  final JobStore Function(D deps)? _jobStore;

  /// Gives the job store from the dependencies of a work, or `null` if the app has no job store.
  JobStore Function(D deps)? get jobStore => _jobStore;

  final D Function(R root)? _unbound;
  final D Function(R root)? _effectDeps;
  final RouteTable<D> _table;
  final ReplyEncoder _encoder;

  /// The routes of the app, in the sequence that [build] got them.
  List<Route<Object?, D>> get routes => _table.routes;

  /// The status of each domain kind that a route documents, by its code, for example `{'shop.sku_taken': 409}`.
  ///
  /// The map has the kinds of `Endpoint.documentedIssues`: the issues of each endpoint, and the issues of each
  /// `ResponseSpec.problem`. It has no kind of cadence. `cadence messages` uses it to find the entries to translate.
  Map<String, int> get domainKinds => {
    for (final route in routes)
      for (final infos in route.endpoint.documentedIssues.values)
        for (final info in infos)
          if (!info.code.startsWith('cadence.')) info.code: info.status,
  };

  /// Gives an app that has the settings of this app, and only the [routes].
  ///
  /// An adapter uses it when the runtime does the routing, for example a file route of dart_frog. The engine then
  /// gives `404`, and `405` with `Allow`, from the [routes] only, and picks a route by the version of the request.
  ///
  /// The app finds each route by its endpoint name, and uses its own route with that name. If the app has no route
  /// with the name, the result is a `Fail` with `NotFound` at `/routes/<endpoint name>`. The result shares the
  /// dependencies, the stores and the observability of this app. This method does no I/O and does not throw.
  Checked<App<R, D>> only(Iterable<Route<Object?, Object?>> routes) {
    final startup = StartupIssues();
    final chosen = <Route<Object?, D>>[];
    for (final route in routes) {
      final name = route.endpoint.name;
      switch (_table.byName(name)) {
        case null:
          startup.route(name, const NotFound('route'), 'the app has no route with this name.');
        case final own when !chosen.contains(own):
          chosen.add(own);
        case _:
          break;
      }
    }
    if (startup.hasErrors) return startup.finish(() => this);
    final table = startup.take(RouteTable.build(chosen));
    return startup.finish(() => _withTable(table!));
  }

  /// Gives an app that has the settings of this app, and the routes that [change] gives for each route.
  ///
  /// A tool uses it to change the handlers, and to keep the endpoints, for example the mock server of
  /// `cadence_test`. Each new route must keep the endpoint name of its old route. If [change] gives a different
  /// name, or a route table that is not correct, the result is a `Fail` with each issue. The result shares the
  /// dependencies, the stores and the observability of this app. This method does no I/O and does not throw.
  Checked<App<R, D>> mapRoutes(Route<Object?, D> Function(Route<Object?, D> route) change) {
    final startup = StartupIssues();
    final changed = <Route<Object?, D>>[];
    for (final route in _table.routes) {
      final next = change(route);
      if (next.endpoint.name != route.endpoint.name) {
        startup.route(
          route.endpoint.name,
          const Inconsistent(['name'], 'route_renamed'),
          'the new route has the name ${next.endpoint.name}.',
        );
      }
      changed.add(next);
    }
    if (startup.hasErrors) return startup.finish(() => this);
    final table = startup.take(RouteTable.build(changed));
    return startup.finish(() => _withTable(table!));
  }

  /// Gives an app that has the settings of this app, and the routes of [table].
  App<R, D> _withTable(RouteTable<D> table) => ._(
    root,
    work,
    workDefaults,
    commitWhen,
    _unbound,
    effectRegistry,
    jobRegistry,
    _jobStore,
    _effectDeps,
    table,
    authenticator,
    codecs,
    system,
    versions,
    idempotencyPolicy,
    _idempotency,
    _outbox,
    security,
    contracts,
    warnings,
    _encoder,
    observability,
    interceptors,
    messages,
    languages,
    defaultLanguage,
    paging,
    rateLimits,
    _rateStore,
    clock,
    namespace,
    flags,
    operationsBuilder,
    maxEffects,
  );

  /// Gives the listing of the routes and the startup warnings. Write it to the start log, so a person can see what
  /// the app has.
  RouteListing describe() => .new([
    for (final route in _table.routes) RouteEntry.of(route.endpoint, noWork: _noWork(route)),
  ], warnings: warnings);

  /// Gives the response for [request]. This method does not throw. It is [handle] without the trace.
  ///
  /// If the request has after-response work, this method starts it in a later event, and does not wait for it.
  /// An adapter that must control the work uses [handle] and runs `Handled.afterResponse` itself.
  Future<RawResponse> call(RawRequest request) async {
    final handled = await handle(request);
    if (handled.afterResponse case final work?) unawaited(Future(work));
    return handled.response;
  }

  /// Gives the response for [received] and the [DecisionTrace] of the request. This method does not throw.
  ///
  /// The engine does the SYSTEM phase first, with the checks of [system]:
  ///
  /// - A path with no route gives a `404` problem.
  /// - `OPTIONS` gives `204` with the header `Allow`.
  /// - A method that the path does not accept gives a `405` problem with `Allow`.
  ///
  /// The safety net catches each exception of the request, also an error of a future that the code did not await:
  ///
  /// - Before the response, the exception gives a `500` problem that shows only `cadence.internal`. The trace ends
  ///   at `safety_net`, with a `SafetyNet` step.
  /// - The app writes each exception to the log as an error, with `handler.threw` set to `true`.
  /// - After the response, the exception does not change the response. The log has `afterResponse` set to `true`.
  ///
  /// Each response gets the post steps, also a problem:
  ///
  /// - The header `X-Request-Id` is the id of the request. It replaces an `X-Request-Id` of the handler.
  /// - The security headers of `SecurityPolicy.headers` replace the same headers of the handler. The engine removes
  ///   `Server` and `X-Powered-By`. A response to an HTTPS request gets `Strict-Transport-Security`.
  /// - The response to an authenticated caller gets `Cache-Control: no-store`, so a shared cache does not keep it.
  ///   A response that sets a cookie also gets it, if the handler gave no `Cache-Control`.
  /// - The response to `HEAD` has no body. It keeps the headers, the `Content-Type` and the `Content-Encoding`.
  Future<Handled> handle(RawRequest received) => _handle(received, explain: false);

  /// Gives the response and the [DecisionTrace] of a dry run of [received]. This method does not throw.
  ///
  /// The dry run does the same steps as [handle] until the handler. Then it stops:
  ///
  /// - It does not claim an idempotency key, and it does not call the handler.
  /// - The unit of work rolls back, so no data changes and no effect goes out.
  /// - If the request gets to the handler, the response is `204`, and the trace ends at `handle` with the answer
  ///   `skipped`. Else the response is the response of the step that stopped the request.
  ///
  /// The trace has the note `explain`. The dry run counts the request in the rate limits, the same as [handle].
  /// The reason is that the rate limit store has no check that does not count. The interceptors run.
  Future<Handled> explain(RawRequest received) => _handle(received, explain: true);

  Future<Handled> _handle(RawRequest received, {required bool explain}) {
    final parent = _parentSpan(received);
    final identified = _withRequestId(received);
    final request = parent == null
        ? identified
        : identified.copyWith(meta: identified.meta.withTraceId(parent.traceId));
    final trace = TraceRecorder(
      requestId: request.meta.requestId,
      traceId: request.meta.traceId,
      parentSpanId: parent?.spanId,
      tracestate: parent?.tracestate,
    );
    if (!identical(request, received)) trace.note('request_id.adapter', received.meta.requestId);
    if (explain) {
      _explaining[trace] = true;
      trace.note('explain', true);
    }
    final done = Completer<Handled>();
    runZonedGuarded(
      () async {
        final Handled handled;
        try {
          handled = await _answer(request, trace);
        } on Object catch (error, stackTrace) {
          if (!done.isCompleted) done.complete(_safetyNet(request, trace, error, stackTrace));
          return;
        }
        if (done.isCompleted) return;
        // A header with CR, LF or NUL can split the response. A server also refuses a name that is not a token, and a
        // value with a character that is not visible ASCII. Give a `500` in its place.
        if (_unsafeHeader(handled.response.headers) case final name?) {
          final error = StateError('the response header $name is not a token, or its value is not visible ASCII');
          done.complete(_safetyNet(request, trace, error, .current));
          return;
        }
        done.complete(handled);
      },
      (error, stackTrace) {
        if (done.isCompleted) {
          _logThrown(request, error, stackTrace, afterResponse: true);
        } else {
          done.complete(_safetyNet(request, trace, error, stackTrace));
        }
      },
    );
    return done.future.then((handled) async {
      Handled result;
      try {
        result = _undeclared(request, _post(request, handled));
      } on Object {
        // If a post step throws, send the response without the post steps. `handle` does not throw.
        result = handled;
      }
      await _dropHeld(trace, result.response);
      result = _freeSlots(request, trace, result);
      final logs = observability.logs;
      if (logs.summary) {
        RequestSummary.of(result.trace).writeTo(_requestLogger(request), logBadRequests: logs.logBadRequests);
      }
      final kept = _keepTrace(request, _measure(request, result));
      return kept.withWriteTimeout(_writeTimeouts[kept.trace.endpoint] ?? _writeTimeout);
    });
  }

  /// The write timeout of each endpoint, by the name of the endpoint.
  late final Map<String, Duration?> _writeTimeouts = {
    for (final route in _table.routes) route.endpoint.name: security.limits.timeoutsOf(route.endpoint).write,
  };

  /// The write timeout of a request that no route matched.
  late final Duration? _writeTimeout = security.limits.timeouts.over(.standard).write;

  /// The longest time that a server waits for the rest of a body that the engine did not read.
  ///
  /// For example, the engine gives `404` or `401` and does not read the body. The time is the `bodyIdle` time of the
  /// security policy, or 30 seconds if it has none. After this time, the server sends the response and closes the
  /// connection.
  late final Duration unreadBodyWait = security.limits.timeouts.over(.standard).bodyIdle ?? const Duration(seconds: 30);

  /// Gives [result] with one more step after the response: the app keeps the trace in `Observability.traces`.
  ///
  /// If the policy has no store, or if its rules do not keep the trace, gives [result]. If the trace is not JSON or
  /// the store fails, the app drops the trace. This method does not throw.
  Handled _keepTrace(RawRequest request, Handled result) {
    final TracePolicy(:store, :keep) = observability.traces;
    if (store == null || keep == null) return result;
    try {
      if (!keep.keeps(result.trace, request)) return result;
    } on Object {
      return result;
    }
    final after = result.afterResponse;
    return Handled(
      result.response,
      result.trace,
      effects: result.effects,
      streamed: result.streamed,
      afterResponse: () async {
        if (after != null) await after();
        try {
          if (StoredTrace.of(result.trace, redaction: observability.redaction) case Pass(:final value)) {
            await store.save(value);
          }
        } on Object {
          // Drop the trace. A trace store must not stop the work after the response.
        }
      },
    );
  }

  /// Gives the standard metrics of [result] to `Observability.metrics`, and its spans to `Observability.spans`.
  /// Returns [result].
  ///
  /// If [result] has work after the response, the returned result measures each delivery of an effect after that
  /// work. A method that is not in `SystemPolicy.knownMethods` is `_OTHER` in each metric and span. This method does
  /// not throw. If the export throws, the app drops the measurement.
  Handled _measure(RawRequest request, Handled result) {
    final export = observability.metrics;
    void record(Metric metric) {
      try {
        export.record(metric);
      } on Object {
        // Drop the measurement. A metric must not change the response.
      }
    }

    String typeOf(SettledEffect settled) => switch (settled.effect) {
      Analytics(:final event) => '${event.runtimeType}',
      final effect => '${effect.runtimeType}',
    };
    String modeOf(SettledEffect settled) => settled.eager ? 'eager' : (settled.delivery?.name ?? 'none');
    // A client can send any method. A method that the app does not know is `_OTHER` in the metrics and the spans, as
    // the semantic conventions of OpenTelemetry say. Else each new method makes a new metric and a new span name.
    final method = system.knownMethods.contains(request.method) ? request.method.value : StandardMetrics.otherMethod;
    try {
      final spans = observability.spans;
      for (final span in requestSpans(result.trace, method, namespace: namespace)) {
        spans.record(span);
      }
    } on Object {
      // Drop the spans. A span must not change the response.
    }
    try {
      StandardMetrics.ofRequest(result.trace, method, namespace: namespace).forEach(record);
      for (final settled in result.effects) {
        final outcome = settled.status == .discarded ? 'dropped' : 'recorded';
        record(StandardMetrics.effect(type: typeOf(settled), mode: modeOf(settled), outcome: outcome));
      }
    } on Object {
      // Drop the measurements. A metric must not change the response.
    }
    final after = result.afterResponse;
    if (after == null || result.effects.isEmpty) return result;
    return Handled(
      result.response,
      result.trace,
      effects: result.effects,
      streamed: result.streamed,
      afterResponse: () async {
        await after();
        for (final settled in result.effects) {
          switch (settled.status) {
            case .delivered || .failed:
              record(
                StandardMetrics.effect(type: typeOf(settled), mode: modeOf(settled), outcome: settled.status.name),
              );
            case .discarded || .stored || .pending:
              break;
          }
        }
      },
    );
  }

  /// Reads the span of the caller from the W3C `traceparent` header of [request], or gives `null`.
  ///
  /// The header wins over the trace id of the adapter, for example the X-Ray id on AWS Lambda. Thus the server span
  /// joins the trace of the caller. A header that is not correct gives `null`.
  ///
  /// The result keeps the `tracestate` header of [request], if the header is correct.
  SpanContext? _parentSpan(RawRequest request) {
    try {
      return SpanContext.parse(request.header('traceparent'), tracestate: request.header('tracestate'));
    } on Object {
      // The safety net cannot see this step. Use the trace id of the adapter.
      return null;
    }
  }

  /// Gives [request] with the request id of its header `X-Request-Id`, if [SystemPolicy.trustRequestIdHeader] is
  /// `true` and the id agrees with [SystemPolicy.requestIdPattern]. Otherwise gives [request].
  RawRequest _withRequestId(RawRequest request) {
    if (!system.trustRequestIdHeader) return request;
    try {
      final id = request.header('x-request-id')?.trim();
      if (id == null || !SystemPolicy.requestIdPattern.hasMatch(id) || id == request.meta.requestId) return request;
      return request.copyWith(meta: request.meta.withRequestId(id));
    } on Object {
      // The safety net cannot see this step. Keep the request as it is.
      return request;
    }
  }

  /// Adds the version headers of [versions] to [headers].
  ///
  /// - If the engine found the version of the request, the header [VersionPolicy.echoHeader] gives it. The note
  ///   `version` of the [trace] has the version.
  /// - Each name of [VersionPolicy.varyHeaders] is in `Vary`, also for a problem. A cache must keep a different
  ///   response for each version.
  Headers _versionHeaders(Headers headers, DecisionTrace trace) {
    var result = headers;
    if (versions.echoHeader case final name?) {
      for (final step in trace.steps) {
        if (step case NoteRecorded(key: 'version', value: {'version': final String version})) {
          result = result.set(name, version);
        }
      }
    }
    return _addVary(result, versions.varyHeaders);
  }

  /// The descriptions of the incoming contracts that have a deprecated field, by the name of the endpoint. The value
  /// is `null` if the contract has no deprecated field.
  final _deprecatable = <String, SchemaDescription?>{};

  /// Records the note `deprecated_used` for each deprecated field in [parts], and for the [version] if it is
  /// deprecated. Each note has the name of the [endpoint].
  void _noteDeprecations(Endpoint<Object?> endpoint, RequestParts parts, ApiVersion version, TraceRecorder trace) {
    final description = _deprecatable.putIfAbsent(endpoint.name, () {
      final described = endpoint.incoming.describe();
      return hasDeprecatedField(described) ? described : null;
    });
    final uses = [
      if (versions.infoOf(version) case VersionInfo(:final deprecated?, :final sunset, :final migrationGuide))
        DeprecatedUse(version: version, since: deprecated, sunset: sunset, link: migrationGuide),
      if (description != null) ...deprecatedFields(description, parts),
    ];
    for (final use in uses) {
      trace.note('deprecated_used', {'endpoint': endpoint.name, ...use.toData()});
    }
  }

  /// The deprecated uses of a request: its version, if the version is deprecated, and each deprecated field in the
  /// notes `deprecated_used` of the [trace].
  ///
  /// A retired version is also a use. Thus its `410` has the `Sunset` and the `Link` to the migration guide.
  List<DeprecatedUse> _deprecatedUses(DecisionTrace trace) {
    final uses = <DeprecatedUse>[];
    for (final step in trace.steps) {
      switch (step) {
        case NodeVisited(node: Node.resolveVersion, :final issues?):
          for (final issue in issues) {
            if (issue.kind case VersionRetired(:final version) when versions.infoOf(version) != null) {
              final info = versions.infoOf(version)!;
              uses.add(
                DeprecatedUse(
                  version: version,
                  since: info.deprecated ?? info.sunset,
                  sunset: info.sunset,
                  link: info.migrationGuide,
                ),
              );
            }
          }
        case NoteRecorded(key: 'version', value: {'version': final String text}):
          for (final info in versions.versions) {
            if ('${info.version}' == text && info.deprecated != null) {
              uses.add(
                DeprecatedUse(
                  version: info.version,
                  since: info.deprecated,
                  sunset: info.sunset,
                  link: info.migrationGuide,
                ),
              );
            }
          }
        case NoteRecorded(
          key: 'deprecated_used',
          value: {'field': final String field} && final data,
        ):
          uses.add(
            DeprecatedUse(field: field, since: parseIsoDate(data['since']), sunset: parseIsoDate(data['sunset'])),
          );
        // The loop reads only some notes of the trace. Each other step has no effect.
        // ignore: avoid-wildcard-cases-with-sealed-classes
        default:
          break;
      }
    }
    return uses;
  }

  /// Gives the `204` of an `OPTIONS` request with the [allow] methods. A CORS preflight also gets the CORS headers, if
  /// the policy allows its origin.
  Handled _preflight(RawRequest request, TraceRecorder trace, List<String> allow) {
    var headers = const Headers.empty().add('allow', allow.join(', '));
    if (_isPreflight(request)) {
      final origin = request.header('origin')!;
      final allowed = security.cors!.allows(origin);
      trace.note('cors.preflight', allowed ? 'allowed' : 'refused');
      if (allowed) headers = _preflightHeaders(headers, origin, allow);
    }
    final response = RawResponse(status: 204, headers: headers);
    return Handled(response, trace.finish(status: 204, terminalNode: .isMethodOptions));
  }

  /// Whether [request] is a CORS preflight, and the app has CORS: an `OPTIONS` request with the headers `Origin`
  /// and `Access-Control-Request-Method`.
  bool _isPreflight(RawRequest request) =>
      security.cors != null &&
      request.method == HttpMethod.options &&
      request.header('origin') != null &&
      request.header('access-control-request-method') != null;

  /// The value of `Access-Control-Allow-Origin` for the allowed [origin]: `*` if each origin can call the app with
  /// no credentials, else the [origin].
  String _allowOrigin(Cors cors, String origin) => cors.anyOrigin && !cors.credentials ? '*' : origin;

  /// Adds the headers of the answer to an allowed preflight from [origin] to [headers].
  ///
  /// The allowed methods are the methods of the route, [allow]. The allowed headers are the headers of the CORS
  /// settings and the request headers that choose the version.
  Headers _preflightHeaders(Headers headers, String origin, List<String> allow) {
    final cors = security.cors!;
    var result = headers.setAll({
      'access-control-allow-origin': _allowOrigin(cors, origin),
      'access-control-allow-methods': allow.join(', '),
      'access-control-allow-headers': _preflightAllowHeaders,
      'access-control-max-age': '${cors.maxAge.inSeconds}',
    });
    if (cors.credentials) result = result.set('access-control-allow-credentials', 'true');
    return _addVary(result, const ['Origin', 'Access-Control-Request-Method', 'Access-Control-Request-Headers']);
  }

  /// The value of `Access-Control-Allow-Headers` of an allowed preflight, in alphabetical order.
  ///
  /// It has the headers of the CORS settings and the request headers that choose the version, but not `Accept`. The
  /// engine computes it one time. Read it only if the app has CORS.
  late final String _preflightAllowHeaders = ({
    ...?security.cors?.allowHeaders,
    for (final name in versions.varyHeaders)
      if (name.toLowerCase() != 'accept') name.toLowerCase(),
  }.toList()..sort()).join(', ');

  /// The value of `Access-Control-Expose-Headers`, in alphabetical order: the CORS settings and the version header.
  ///
  /// The engine computes it one time. Read it only if the app has CORS.
  late final String _exposedHeaders = ({
    ...?security.cors?.exposeHeaders,
    ?versions.echoHeader?.toLowerCase(),
  }.toList()..sort()).join(', ');

  /// Adds the headers of an allowed preflight to [headers], the answer of a route with its own `OPTIONS` endpoint.
  ///
  /// The allowed methods are the methods of the path in each version. If the policy does not allow the origin, the
  /// headers do not change, and the browser refuses the request.
  Headers _routePreflightHeaders(RawRequest request, Headers headers) {
    final origin = request.header('origin')!;
    if (!security.cors!.allows(origin)) return headers;
    final methods = _table.allowedMethods(versions.unversionedPath(request.routePath));
    return _preflightHeaders(headers, origin, [
      for (final allowed in {...methods, HttpMethod.options}) allowed.value,
    ]);
  }

  /// Adds the CORS headers of a response that is not a preflight to [headers].
  ///
  /// If the app has CORS, and the `Origin` of [request] is allowed, the response gets `Access-Control-Allow-Origin`
  /// and `Access-Control-Expose-Headers`. The exposed headers have the version header. If the value of
  /// `Access-Control-Allow-Origin` depends on the origin, the response gets `Vary: Origin`.
  Headers _corsHeaders(RawRequest request, Headers headers) {
    final cors = security.cors;
    if (cors == null) return headers;
    var result = cors.anyOrigin && !cors.credentials ? headers : _addVary(headers, const ['Origin']);
    final origin = request.header('origin');
    if (origin == null || !cors.allows(origin)) return result;
    result = result
        .set('access-control-allow-origin', _allowOrigin(cors, origin))
        .set('access-control-expose-headers', _exposedHeaders);
    if (cors.credentials) result = result.set('access-control-allow-credentials', 'true');
    return result;
  }

  /// The cache policy of each endpoint that has one, by the name of the endpoint.
  late final Map<String, CachePolicy> _caches = {
    for (final route in _table.routes)
      if (route.endpoint.cache != .none) route.endpoint.name: route.endpoint.cache,
  };

  /// Sets `Cache-Control` in [headers] for a response with the [status].
  ///
  /// - A `2xx` or `304` response of an endpoint with a cache policy gets the policy. If the engine authenticated
  ///   the caller (the note `auth.subject`), only a private policy applies. A public policy then gives `no-store`.
  ///   A response that sets a cookie has the same rule.
  /// - Each other response to an authenticated caller gets `no-store`.
  /// - Each other response that sets a cookie gets `no-store`, if the handler gave no `Cache-Control`.
  /// - Each other response keeps the `Cache-Control` of the handler.
  Headers _cacheControl(Headers headers, int status, DecisionTrace trace) {
    final authenticated = trace.steps.any((step) => step is NoteRecorded && step.key == 'auth.subject');
    final setsCookie = headers.contains('set-cookie');
    final policy = _caches[trace.endpoint];
    if (policy != null && ((status >= 200 && status < 300) || status == 304)) {
      if (!(authenticated || setsCookie) || policy.scope == .private) {
        return headers.set('Cache-Control', policy.headerValue!);
      }
    }
    if (authenticated || (setsCookie && !headers.contains('cache-control'))) {
      return headers.set('Cache-Control', 'no-store');
    }
    return headers;
  }

  /// Adds each of [names] to the `Vary` of [headers], if `Vary` does not have it. Each name gets its own `Vary`.
  ///
  /// The method reads `Vary` one time for all [names], and makes one copy of [headers].
  static Headers _addVary(Headers headers, Iterable<String> names) {
    final varied = {for (final value in headers.values('vary')) ..._varyParts(value)};
    final added = <String>[];
    for (final name in names) {
      if (varied.contains(name.toLowerCase())) continue;
      added.add(name);
      varied.addAll(_varyParts(name));
    }
    return added.isEmpty ? headers : headers.addAll(Headers.of({'vary': added}));
  }

  /// The names in the `Vary` [value], in lower case.
  static Iterable<String> _varyParts(String value) => value.split(',').map((part) => part.trim().toLowerCase());

  /// The post steps for each response: the header `X-Request-Id`, the security headers, `no-store` for an
  /// authenticated caller, the version headers, and no body for `HEAD`.
  Handled _post(RawRequest request, Handled handled) {
    final response = handled.response;
    final body = response.body;
    final strip = request.method == HttpMethod.head && (body.stream != null || (body.bytes?.isNotEmpty ?? false));
    final secure = security.headers;
    var headers = response.headers.set('x-request-id', request.meta.requestId).resetAll(SecureHeaders.removed);
    // An HTML page gets the HTML policy. The route can add sources to it, but it cannot remove a source.
    final html = body.contentType?.toLowerCase().startsWith('text/html') ?? false;
    final routePolicy = response.headers.first('content-security-policy');
    headers = headers.setAll(SecureHeaders.values);
    if (html) headers = headers.set('Content-Security-Policy', SecureHeaders.htmlPolicyWith(routePolicy));
    if (secure.hstsFor(request.uri)) headers = headers.set('Strict-Transport-Security', secure.hstsValue);
    headers = _cacheControl(headers, response.status, handled.trace);
    headers = _versionHeaders(headers, handled.trace);
    if (!_isPreflight(request)) {
      headers = _corsHeaders(request, headers);
    } else if (headers.first('access-control-allow-origin') == null) {
      // A route with its own `OPTIONS` endpoint answered the preflight. Add the preflight headers to its answer.
      headers = _routePreflightHeaders(request, headers);
    }
    headers = deprecationHeaders(headers, _deprecatedUses(handled.trace), now: clock.now());
    if (languages.isNotEmpty) headers = _addVary(headers, const ['Accept-Language']);
    return Handled(
      RawResponse(
        status: response.status,
        headers: headers,
        // A `HEAD` response has no bytes, but it keeps the length of the `GET` body (RFC 9110, section 9.3.2).
        // The adapter writes that length to `Content-Length`. A stream of unknown length gives no length.
        body: strip
            ? EncodedBody.stream(
                const Stream.empty(),
                length: body.length,
                contentType: body.contentType,
                contentEncoding: body.contentEncoding,
              )
            : body,
      ),
      handled.trace,
      afterResponse: handled.afterResponse,
      effects: handled.effects,
    );
  }

  /// Compares the issues of a problem response with the issues that its endpoint documents.
  ///
  /// For each code that the endpoint does not document, the trace gets the note `issues.undeclared`, and the
  /// metric `cadence.issues.undeclared` counts it. The app writes one `warn` log for each endpoint and code. The
  /// response does not change. The internal issues, the `429` issues of the limits of the app, and the responses
  /// `500` and `503` and of an interceptor are not compared.
  Handled _undeclared(RawRequest request, Handled handled) {
    final trace = handled.trace;
    final name = trace.endpoint;
    final status = trace.status;
    if (name == null || status < 400 || status == 500 || status == 503) return handled;
    if (trace.terminalNode == .intercepted) return handled;
    final documented = _documentedCodes[name];
    if (documented == null) return handled;
    final limits = {RateLimited.info.code, QuotaExceeded.info.code};
    final codes = {
      for (final issue in trace.terminalIssues)
        if (issue.kind.visibility != .internal && !documented.contains(issue.code) && !limits.contains(issue.code))
          issue.code,
    };
    if (codes.isEmpty) return handled;
    for (final code in codes) {
      if (!_undeclaredWarned.add('$name $code')) continue;
      _logger.warn(
        'An endpoint gave an issue that it does not declare. Add the kind to its issues.',
        fields: {'requestId': request.meta.requestId, 'endpoint': name, 'code': code},
      );
    }
    return Handled(
      handled.response,
      DecisionTrace(
        requestId: trace.requestId,
        traceId: trace.traceId,
        parentSpanId: trace.parentSpanId,
        span: trace.span,
        startedAt: trace.startedAt,
        duration: trace.duration,
        status: status,
        terminalNode: trace.terminalNode,
        endpoint: name,
        routeTemplate: trace.routeTemplate,
        workId: trace.workId,
        droppedSteps: trace.droppedSteps,
        steps: [
          ...trace.steps,
          for (final code in codes) NoteRecorded(trace.duration, StandardMetrics.undeclaredNote, code),
        ],
      ),
      afterResponse: handled.afterResponse,
      effects: handled.effects,
      streamed: handled.streamed,
    );
  }

  /// Gives the name of the first header of [headers] that a server cannot send, or `null`.
  ///
  /// The name must be a token of RFC 9110. The value must have only visible ASCII, the space and the tab. For a
  /// file name that is not ASCII, use `filename*` of RFC 8187 in `Content-Disposition`.
  static String? _unsafeHeader(Headers headers) {
    for (final MapEntry(:key, :value) in headers.entries) {
      if (!_token.hasMatch(key) || !_fieldValue.hasMatch(value)) return key;
    }
    return null;
  }

  static final _token = RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$");
  static final _fieldValue = RegExp(r'^[\x20-\x7E\t]*$');

  /// Gives the `500` response for an exception, records it in the [trace], and writes it to the log.
  Handled _safetyNet(RawRequest request, TraceRecorder trace, Object error, StackTrace stackTrace) {
    _logThrown(request, error, stackTrace);
    final issues = Issues.single(Unexpected(error, stackTrace));
    trace
      ..safetyNet(error, stackTrace)
      ..visit(.safetyNet, .fail, issues: issues);
    return _reject(request, trace, .safetyNet, issues, accept: .any);
  }

  /// Writes an exception to the log as an error. The redaction pass of the logger applies to the message.
  void _logThrown(RawRequest request, Object error, StackTrace stackTrace, {bool afterResponse = false}) {
    _requestLogger(request).error(
      'The code threw an exception. Return failures as values.',
      fields: {
        'handler.threw': true,
        if (afterResponse) 'afterResponse': true,
        'errorType': error.runtimeType.toString(),
        'error': _text(error),
        'stackHash': SafetyNet.hashOf(stackTrace),
        'stackTrace': _text(stackTrace),
      },
    );
  }

  /// The logger of [request]. Each record has the fields of the request.
  ///
  /// The fields are `requestId`, `traceId`, `method` and `path`. If you give the [endpoint], the fields also have
  /// `routeTemplate` and `endpoint`. If you give the [version], the fields also have `version`. A field with no
  /// value is not in the record. If the URI of the request throws, the record has no `path`. This method does not
  /// throw.
  Logger _requestLogger(RawRequest request, {Endpoint<Object?>? endpoint, ApiVersion? version}) {
    String? path;
    try {
      path = request.uri.path;
    } on Object {
      path = null;
    }
    return _logger.child({
      'requestId': request.meta.requestId,
      'traceId': ?request.meta.traceId,
      'method': request.method.value,
      'path': ?path,
      'routeTemplate': ?endpoint?.path,
      'endpoint': ?endpoint?.name,
      'version': ?version?.toString(),
    });
  }

  /// The text of [value]. If `toString` throws, gives a text with the type of [value].
  static String _text(Object value) {
    try {
      return value.toString();
    } on Object {
      return 'a ${value.runtimeType} that has no text';
    }
  }

  Future<Handled> _answer(RawRequest request, TraceRecorder trace) async {
    final accept = AcceptHeader.parse(request.header('accept'));
    Handled halt(Node node, Answer answer, Issues issues, {int? status}) {
      trace.visit(node, answer, issues: issues);
      return _reject(request, trace, node, issues, accept: accept, status: status);
    }

    if (system.isServiceAvailable?.call() case Fail(:final issues)) {
      return halt(.isServiceAvailable, .no, issues, status: 503);
    }
    trace.visit(.isServiceAvailable, .yes);

    final uri = request.uri;
    final uriLength = uri.path.length + (uri.hasQuery ? uri.query.length + 1 : 0);
    final limits = security.limits;
    if (uriLength > limits.uriLength) {
      final bound = Bound(measure: .length, limit: limits.uriLength);
      return halt(.isUriTooLong, .yes, Issues.single(TooLarge(bound), source: .path), status: 414);
    }
    trace.visit(.isUriTooLong, .no);

    if (request.headers.byteLength > limits.headerBytes) {
      final bound = Bound(measure: .bytes, limit: limits.headerBytes);
      final issues = Issues.single(TooLarge(bound), source: .header);
      return halt(.areHeadersTooLarge, .yes, issues, status: 431);
    }
    trace.visit(.areHeadersTooLarge, .no);

    // The check of the dot segments runs after the router, so that it can read the flag of the route.
    final dotted = !limits.allowDotSegments && hasDotSegment(uri.path);
    Handled refuseDotSegments() => halt(
      .hasDotSegments,
      .yes,
      Issues.single(
        const Malformed('path'),
        source: .path,
        hint: const Because('A segment of the path has only dots, for example "..".'),
      ),
      status: 400,
    );

    // A browser sends a preflight with no version header, and with `Accept: */*`. Thus answer it before the version
    // resolution, with the methods of the path in each version. A path with a dot segment does not get this answer.
    if (!dotted && _isPreflight(request)) {
      final methods = _table.allowedMethods(versions.unversionedPath(request.routePath));
      if (methods.isNotEmpty && !methods.contains(HttpMethod.options)) {
        trace
          ..visit(.routeMatched, .yes)
          ..visit(.isMethodOptions, .yes);
        return _preflight(request, trace, [
          for (final allowed in {...methods, HttpMethod.options}) allowed.value,
        ]);
      }
    }

    final ResolvedVersion resolved;
    switch (resolveVersionWith(versions, accept, request, now: clock.now())) {
      case Fail(:final issues):
        return halt(.resolveVersion, .fail, issues, status: issues.status);
      case Pass(:final value):
        resolved = value;
    }
    if (!versions.isSingle) {
      trace
        ..visit(.resolveVersion, .pass)
        ..note('version', {
          'version': '${resolved.version}',
          'source': ?resolved.source?.label,
          if (resolved.requested case final requested? when requested != resolved.version) 'requested': '$requested',
        });
    }
    final matches = _table.matches(resolved.path);

    final method = request.method;
    if (!system.knownMethods.contains(method)) {
      return halt(.isMethodImplemented, .no, Issues.single(NotImplemented(method.value)), status: 501);
    }
    trace.visit(.isMethodImplemented, .yes);

    final version = resolved.version;
    final methods = matches.allowedMethods(version: version);
    if (methods.isEmpty) {
      if (dotted) {
        trace.visit(.routeMatched, .no);
        return refuseDotSegments();
      }
      final available = matches.availableIn(versions.known);
      final hint = available.isEmpty ? null : AvailableIn(available);
      return halt(.routeMatched, .no, Issues.single(const NotFound('route'), hint: hint));
    }
    trace.visit(.routeMatched, .yes);
    final allow = [
      for (final allowed in {...methods, HttpMethod.options}) allowed.value,
    ];

    Handled notAllowed(Node node, Answer answer) {
      if (dotted) return refuseDotSegments();
      final handled = halt(node, answer, Issues.single(MethodNotAllowed(method.value, allow)), status: 405);
      return handled.withHeader('allow', allow.join(', '));
    }

    if (method == HttpMethod.options && !methods.contains(HttpMethod.options)) {
      if (dotted) return refuseDotSegments();
      trace.visit(.isMethodOptions, .yes);
      return _preflight(request, trace, allow);
    }
    trace.visit(.isMethodOptions, .no);

    if (method == HttpMethod.trace && !system.allowTrace) return notAllowed(.isMethodTrace, .yes);
    trace.visit(.isMethodTrace, .no);

    switch (matches.find(method, version: version)) {
      case RouteMatched(:final route, :final parameters):
        trace
          ..endpoint = route.endpoint.name
          ..routeTemplate = route.endpoint.path
          ..visit(.isMethodAllowed, .yes);
        if (dotted) {
          if (!route.allowDotSegments) return refuseDotSegments();
          trace.visit(.hasDotSegments, .skipped);
        }
        if (_shed(route, trace) case final issues?) {
          final wait = security.limits.inFlightRetryAfter;
          return halt(
            .isOverloaded,
            .yes,
            issues,
            status: 503,
          ).withHeader('retry-after', '${wholeSeconds(wait)}', replace: true);
        }
        final rates = _rates[trace] = _RateHeaders();
        final earlyLimits = rateLimits.of(route.endpoint).where(checksEarly).toList();
        final early = rateLimitChecks(earlyLimits, app: rateLimits, endpoint: route.endpoint, request: request);
        final earlySlots = concurrentBuckets(earlyLimits, app: rateLimits, endpoint: route.endpoint, request: request);
        if (await _rateLimit(early, request, trace, declared: earlyLimits.isNotEmpty, slots: earlySlots)
            case (final issues, final answer)?) {
          return rates.apply(halt(.isRateLimited, answer, issues));
        }
        Handled? processed;
        Future<RawResponse> engine(Exchange<R> exchange) async {
          final handled = await _process(exchange, route, accept);
          processed = handled;
          return handled.response;
        }
        final exchange = Exchange<R>(
          request: request,
          endpoint: route.endpoint,
          pathParameters: parameters,
          root: root,
          trace: trace,
          version: version,
        );
        final response = await _intercept(exchange, 0, engine);
        switch (processed) {
          case null:
            trace.visit(.intercepted, .yes);
            return rates.apply(
              Handled(response, trace.finish(status: response.status, terminalNode: .intercepted)),
            );
          case final handled when identical(handled.response, response):
            return rates.apply(handled);
          case final handled:
            // An interceptor replaced the response. The work settled, so its after-response work stays.
            return rates.apply(
              Handled(
                response,
                trace.finish(status: response.status, terminalNode: handled.trace.terminalNode),
                afterResponse: handled.afterResponse,
                effects: handled.effects,
              ),
            );
        }
      case RouteMethodNotAllowed() || RouteNotFound() || RouteNotInVersion():
        return notAllowed(.isMethodAllowed, .no);
    }
  }

  /// Runs the interceptor at [index] around the rest of the request. After the last interceptor, runs [engine].
  ///
  /// Each interceptor gets a `next` function that it can call one time. A second call throws a `StateError`, and the
  /// safety net gives a `500`.
  Future<RawResponse> _intercept(Exchange<R> exchange, int index, Next<R> engine) async {
    if (index == interceptors.length) return engine(exchange);
    // The check above keeps the index in the range of the list.
    // ignore: avoid-unsafe-collection-methods
    final interceptor = interceptors[index];
    final startedAt = exchange.trace.elapsed;
    var calledNext = false;
    var swappedRoot = false;
    final response = await interceptor.intercept(exchange, (next) {
      if (calledNext) throw StateError('The interceptor ${interceptor.runtimeType} called next two times.');
      calledNext = true;
      swappedRoot = !identical(next.root, exchange.root);
      return _intercept(next, index + 1, engine);
    });
    exchange.trace.interceptor(
      '${interceptor.runtimeType}',
      startedAt,
      swappedRoot: swappedRoot,
      calledNext: calledNext,
    );
    return response;
  }

  /// Runs the request on its [route], after the interceptors, in the unit of work of the request.
  ///
  /// If the app has a [work], the dependencies of the request are bound to a new work. If the work does not begin,
  /// the response is `503`. When the response is made, the settle step commits the work or rolls it back. If the
  /// app has no [work], the dependencies come from the `unbound` function. A route with the scope `WorkScope.none`
  /// gets no work, and its dependencies come from the `unbound` function of [work].
  ///
  /// The request must complete before its deadline. The deadline is the deadline of the runtime, or the time now
  /// plus the timeout of the endpoint, whichever comes first. If the deadline passes, the response is `504`, and
  /// the work rolls back.
  Future<Handled> _process(Exchange<R> received, Route<Object?, D> route, AcceptHeader accept) async {
    final unit = work;
    if (unit is NoUnitOfWork<R, D>) received.trace.note('work.none', unit.reason);
    final deadline = _deadline(route.endpoint, received.request.meta.deadline);
    final exchange = Exchange(
      request: received.request.copyWith(meta: received.request.meta.withDeadline(deadline)),
      endpoint: received.endpoint,
      pathParameters: received.pathParameters,
      root: received.root,
      trace: received.trace,
      version: received.version,
    );
    final request = exchange.request;
    final trace = exchange.trace;
    final noWork = _noWork(route);
    if (noWork) trace.note('work.scope', WorkScope.none.name);
    if (unit == null || unit is NoUnitOfWork || noWork) {
      // `App.build` makes sure that the function exists for each request that comes here.
      final unbound = noWork ? (unit!.unbound ?? _unbound)! : _unbound!;
      RequestContext? ctx;
      final processed = await _beforeDeadline(
        deadline,
        request,
        () => _processWith(exchange, route, accept, unbound(exchange.root), opened: (opened) => ctx = opened),
      );
      final records = ctx?.effects.records ?? const <RecordedEffect>[];
      if (processed == null) {
        // The handler can still run. Its effects do not go out.
        if (records.isNotEmpty) trace.note('effects.discarded', records.length);
        return _timedOut(request, trace, accept, deadline);
      }
      final handled = processed;
      if (records.isEmpty) return handled;
      final discarded = _settled(records, committed: false);
      // With no unit of work, the policy still decides if the effects go out.
      if (!(_explaining[trace] ?? false) && _commits(route, handled, ctx, trace)) {
        final issues = _settler.check(.request, records) ?? _outboxWithNoWork(records);
        if (issues != null) {
          trace.visit(.settle, .fail, issues: issues);
          return _reject(request, trace, .settle, _settleFailed, accept: accept, status: 500).withEffects(discarded);
        }
        trace.note('effects.delivered', records.length);
        final result = handled.trace;
        final settled = _settled(records, committed: true);
        return Handled(
          handled.response,
          trace.finish(status: result.status, terminalNode: result.terminalNode),
          afterResponse: () => _deliver(settled, exchange.root, request, _originOf(request, route, ctx, trace)),
          effects: settled,
        );
      }
      trace.note('effects.discarded', records.length);
      final result = handled.trace;
      return Handled(
        handled.response,
        trace.finish(status: result.status, terminalNode: result.terminalNode),
        effects: discarded,
      );
    }
    final options = WorkOptions.resolve(
      route: route.work,
      app: workDefaults,
      method: request.method,
      deadline: request.meta.deadline,
      now: DateTime.now().toUtc(),
    );
    trace.note('work.options', options.toData());
    final retry = unit.retry;
    for (var attempt = 1; ; attempt++) {
      final (handled, again) = await _attempt(exchange, route, accept, unit, options, deadline);
      if (!again) return handled;
      if (attempt >= retry.attempts) {
        // The attempts ran out. The caller can try again later.
        final issues = Issues.single(UnitOfWork.concurrentUpdate);
        trace.visit(.settle, .fail, issues: issues);
        final rejected = _reject(request, trace, .settle, issues, accept: accept, status: 409);
        final seconds = (retry.backoff.max.inMilliseconds / 1000).ceil();
        final response = rejected.response;
        return Handled(
          RawResponse(
            status: response.status,
            headers: response.headers.set('Retry-After', seconds < 1 ? 1 : seconds),
            body: response.body,
          ),
          rejected.trace,
        );
      }
      trace.note('work.retry', attempt);
      await Future<void>.delayed(retry.backoff.delay(attempt));
    }
  }

  /// The deadline of a request to [endpoint]: the time now plus the timeout, or the deadline of the [runtime] if
  /// it comes first.
  DateTime _deadline(Endpoint<Object?> endpoint, DateTime? runtime) {
    final own = DateTime.now().toUtc().add(security.limits.timeoutsOf(endpoint).request!);
    return runtime != null && runtime.isBefore(own) ? runtime : own;
  }

  /// Gives the result of [run], or `null` if [deadline] passes first.
  ///
  /// The engine cannot stop [run]. If [run] throws after the deadline, the app writes the exception to the log
  /// as an error after the response.
  Future<Handled?> _beforeDeadline(DateTime deadline, RawRequest request, Future<Handled> Function() run) {
    final done = Completer<Handled?>();
    final left = deadline.difference(DateTime.now().toUtc());
    final timer = Timer(left.isNegative ? .zero : left, () {
      if (!done.isCompleted) done.complete(null);
    });
    unawaited(
      run().then(
        (handled) {
          timer.cancel();
          if (!done.isCompleted) done.complete(handled);
        },
        onError: (Object error, StackTrace stackTrace) {
          timer.cancel();
          if (done.isCompleted) {
            _logThrown(request, error, stackTrace, afterResponse: true);
          } else {
            done.completeError(error, stackTrace);
          }
        },
      ),
    );
    return done.future;
  }

  /// Gives the `504` response for a request that did not complete before its [deadline].
  Handled _timedOut(RawRequest request, TraceRecorder trace, AcceptHeader accept, DateTime deadline) {
    final issues = Issues.single(const DeadlineExceeded(), source: .internal);
    trace
      ..note('deadline.passed', deadline.toIso8601String())
      ..visit(.handle, .fail, issues: issues);
    return _reject(request, trace, .handle, issues, accept: accept, status: 504);
  }

  /// Whether [issues] has a `Conflict` that a concurrent update caused.
  static bool _isConcurrentUpdate(Issues? issues) =>
      issues?.any(
        (issue) => switch (issue.kind) {
          Conflict(:final reason) => reason == UnitOfWork.concurrentUpdate.reason,
          // An issue has many kinds, and an app adds its own. The other kinds share one answer.
          // ignore: avoid-wildcard-cases-with-sealed-classes
          _ => false,
        },
      ) ??
      false;

  /// Runs one attempt of the request on its [route], in a new work of [unit].
  ///
  /// Gives the result, and `true` if the work failed as a concurrent update and did not commit. Then the engine can
  /// run the request again.
  Future<(Handled, bool)> _attempt(
    Exchange<R> exchange,
    Route<Object?, D> route,
    AcceptHeader accept,
    UnitOfWork<R, D> unit,
    WorkOptions options,
    DateTime deadline,
  ) async {
    final request = exchange.request;
    final trace = exchange.trace;
    final Work<D> begun;
    switch (await unit.begin(exchange.root, requestId: request.meta.requestId, options: options)) {
      case Fail(:final issues):
        trace
          ..work(.begin, issues: issues)
          ..visit(.isServiceAvailable, .no, issues: issues);
        return (_reject(request, trace, .isServiceAvailable, issues, accept: accept, status: 503), false);
      case Pass(:final value):
        begun = value;
    }
    trace
      ..workId = begun.id
      ..work(.begin, workId: begun.id);
    RequestContext? ctx;
    _KeyClaim? claim;
    var committed = false;
    var eager = const <SettledEffect>[];
    var delivered = const <SettledEffect>[];
    var settled = const <SettledEffect>[];
    var discarded = const <SettledEffect>[];
    Handled handled;
    try {
      final processed = await Work.runIn(
        begun,
        () => _beforeDeadline(
          deadline,
          request,
          () => _processWith(
            exchange,
            route,
            accept,
            begun.deps,
            opened: (opened) => ctx = opened,
            claimed: (value) => claim = value,
          ),
        ),
        onRefused: (work, refusal) => _logRefused(request, work, refusal),
      );
      final records = ctx?.effects.records ?? const <RecordedEffect>[];
      discarded = _settled(records, committed: false);
      // After the deadline, the handler can still run. The work rolls back, so a later store call is refused.
      handled = processed ?? _timedOut(request, trace, accept, deadline);
      // A `HEAD` response has no body, so the client does not read the stream. Then the work settles now.
      final streams = processed != null && processed.streamed && request.method != HttpMethod.head && records.isEmpty;
      if (processed != null && processed.streamed && records.isNotEmpty) {
        final issues = Issues.single(Unexpected(StateError('A stream cannot record effects.')));
        trace.visit(.settle, .fail, issues: issues);
        return (
          _reject(request, trace, .settle, issues, accept: accept, status: 500).withEffects(discarded),
          false,
        );
      }
      if (streams) {
        // The items read the stores while the client reads the body. Thus the work stays open until the stream
        // ends, and then it settles.
        committed = true;
        trace
          ..note('work.held', 'stream')
          ..visit(.settle, .yes);
        final response = handled.response;
        final held = _held[trace] = _Held(begun, request);
        handled = Handled(
          RawResponse(
            status: response.status,
            headers: response.headers,
            body: EncodedBody.stream(
              held.stream = _heldFor(response.body.stream!, held),
              contentType: response.body.contentType,
              fixesMediaType: response.body.fixesMediaType,
            ),
          ),
          handled.trace,
        );
      } else if (processed != null && !(_explaining[trace] ?? false) && _commits(route, handled, ctx, trace)) {
        if (_settler.check(.request, records) case final issues?) {
          // A failure in the settle step keeps nothing. The response becomes a 500.
          trace.visit(.settle, .fail, issues: issues);
          return (
            _reject(request, trace, .settle, _settleFailed, accept: accept, status: 500).withEffects(discarded),
            false,
          );
        }
        // Add the outbox effects in the work, so that they commit with the data.
        final appended = switch (_settler.envelopes(_originOf(request, route, ctx, trace), records)) {
          Pass(value: final envelopes) when envelopes.isEmpty => Checked.ok,
          Pass(value: final envelopes) => await Work.runIn(begun, () async {
            trace.note('effects.appended', envelopes.length);
            return _outbox!(begun.deps).append(envelopes);
          }),
          Fail(:final issues) => Fail<void>(issues),
        };
        if (appended case Fail(:final issues)) {
          trace.visit(.settle, .fail, issues: issues);
          return (
            _reject(request, trace, .settle, issues, accept: accept, status: 500).withEffects(discarded),
            false,
          );
        }
        final pending = _pendingOperations(records, ctx);
        if (pending.isNotEmpty) {
          // Add the operations in the work, so that a client can read them as soon as it gets the response.
          final added = await Work.runIn(begun, () => _addOperations(begun.deps, pending));
          if (added case Fail(:final issues)) {
            trace.visit(.settle, .fail, issues: issues);
            return (
              _reject(request, trace, .settle, issues, accept: accept, status: 500).withEffects(discarded),
              false,
            );
          }
          trace.note('operations.added', pending.length);
        }
        if (claim case final claim?) {
          // Complete or release the key in the work, so that it commits with the data.
          final settled = await Work.runIn(begun, claim.settle);
          trace.note('idempotency.settle', claim.response == null ? 'released' : 'completed');
          if (settled case Fail(:final issues)) {
            trace.visit(.settle, .fail, issues: issues);
            return (
              _reject(request, trace, .settle, issues, accept: accept, status: 500).withEffects(discarded),
              false,
            );
          }
        }
        committed = true;
        final commit = await begun.commit();
        trace.work(.commit, workId: begun.id, issues: commit.issuesOrNull);
        if (commit case Fail(:final issues)) {
          // A failure in the settle step keeps nothing. The response becomes a 500, or the request runs again.
          if (claim case final claim?) await _release(claim, trace);
          trace.visit(.settle, .fail, issues: issues);
          return (
            _reject(request, trace, .settle, issues, accept: accept, status: 500).withEffects(discarded),
            _isConcurrentUpdate(issues),
          );
        }
        trace.visit(.settle, .yes);
        // After the response, the engine delivers the eager outbox effects and the `afterCommit` effects. The relay
        // delivers the other outbox effects, and each eager effect that the engine did not deliver.
        settled = _settled(records, committed: true);
        eager = [
          for (final effect in settled)
            if (effect.delivery == .outbox && effect.eager) effect,
        ];
        delivered = [
          for (final effect in settled)
            if (effect.delivery == .afterCommit) effect,
        ];
        if (eager.isNotEmpty) trace.note('effects.eager', eager.length);
        if (delivered.isNotEmpty) trace.note('effects.delivered', delivered.length);
      } else {
        if (records.isNotEmpty) trace.note('effects.discarded', records.length);
        trace.visit(.settle, .no);
      }
    } finally {
      // Roll back if the work did not commit, also if the request or the policy throws.
      if (!committed) {
        await _rollback(begun, request, trace);
        // Release the key after the rollback, so that the client can send the same key again. A store that
        // claimed the key in the transaction does nothing here.
        if (claim case final claim?) await _release(claim, trace);
      }
    }
    // Make the trace again, so that it has the steps of the settle step.
    final result = handled.trace;
    return (
      Handled(
        handled.response,
        trace.finish(status: result.status, terminalNode: result.terminalNode),
        afterResponse: eager.isEmpty && delivered.isEmpty
            ? null
            : () async {
                await _dispatch(eager, unit, exchange.root, request, trace.span);
                if (delivered.isNotEmpty) {
                  await _deliver(delivered, exchange.root, request, _originOf(request, route, ctx, trace));
                }
              },
        effects: committed ? settled : discarded,
      ),
      !committed && _isConcurrentUpdate(_issuesOf(result)),
    );
  }

  /// Gives the bytes of [body], and settles the work of [held] when the stream ends.
  ///
  /// If the stream ends normally, the work commits. If the client stops the stream, or the stream gives an error,
  /// the work rolls back. A failure of the settle step goes to the log, because the response is sent already.
  Stream<List<int>> _heldFor(Stream<List<int>> body, _Held<D> held) async* {
    held.started = true;
    var complete = false;
    try {
      yield* body;
      complete = true;
    } finally {
      await _settleHeld(held, commit: complete);
    }
  }

  /// Commits or rolls back the work of [held] one time. A failure goes to the log.
  Future<void> _settleHeld(_Held<D> held, {required bool commit}) async {
    if (held.settled) return;
    held.settled = true;
    final work = held.work;
    final settled = commit ? await work.commit() : await work.rollback();
    if (settled case Fail(:final issues)) {
      _logger.error(
        'The work of a stream did not settle.',
        fields: {
          'requestId': held.request.meta.requestId,
          'workId': work.id,
          'issues': _logger.redaction.codes(issues),
        },
      );
    }
  }

  /// Rolls back the held work of the request of [trace] if the final [response] does not send its stream.
  ///
  /// An interceptor can replace the body, and the safety net replaces a response with an unsafe header. Then no
  /// client reads the stream, so the work does not settle at the end of the stream.
  Future<void> _dropHeld(TraceRecorder trace, RawResponse response) async {
    final held = _held[trace];
    if (held == null || held.started || identical(response.body.stream, held.stream)) return;
    await _settleHeld(held, commit: false);
  }

  /// Releases the key of [claim] after a rollback or a failed commit. Then the client can send the same key again.
  ///
  /// If the release fails, the lease of the claim ends later. The [trace] tells the result.
  static Future<void> _release(_KeyClaim claim, TraceRecorder trace) async {
    final released = await claim.store.release(claim.key);
    trace.note('idempotency.release', released is Pass ? 'released' : 'failed');
  }

  /// Asks the commit policy of [route], or of the app, about the response in [handled]. Records the source of the
  /// policy in the [trace].
  bool _commits(Route<Object?, D> route, Handled handled, RequestContext? ctx, TraceRecorder trace) {
    final settlement = Settlement(
      status: handled.response.status,
      endpoint: route.endpoint,
      issues: _issuesOf(handled.trace),
      ctx: ctx,
    );
    trace.note('settle.policy', route.commitWhen == null ? 'app' : 'route');
    return (route.commitWhen ?? commitWhen)(settlement);
  }

  /// Gives the state of each effect in [records], for `Handled.effects`.
  ///
  /// If the request did not commit, each effect is discarded. Else an outbox effect is stored, and an eager effect or
  /// an `afterCommit` effect waits for the work after the response.
  List<SettledEffect> _settled(List<RecordedEffect> records, {required bool committed}) => [
    for (final record in records)
      if (effectRegistry.routeFor(record.effect) case final route)
        SettledEffect._(
          record,
          route?.delivery,
          eager: route?.eager ?? false,
          status: switch (route) {
            _ when !committed || route == null => .discarded,
            EffectRoute(delivery: EffectDelivery.outbox, eager: false) => .stored,
            _ => .pending,
          },
        ),
  ];

  /// Gives an `Unexpected` issue if a route with no unit of work recorded an outbox effect, or `null`.
  Issues? _outboxWithNoWork(List<RecordedEffect> records) {
    if (!records.any((record) => effectRegistry.routeFor(record.effect)!.delivery == .outbox)) return null;
    return Issues.single(
      Unexpected(StateError('The route has no unit of work, so it cannot add an outbox effect. Give it a work.')),
    );
  }

  /// Gives the origin of the effects of [request]: the request, the endpoint of [route], the caller of [ctx],
  /// and the span of [trace].
  EffectOrigin _originOf(RawRequest request, Route<Object?, D> route, RequestContext? ctx, TraceRecorder trace) =>
      .request(
        id: request.meta.requestId,
        endpoint: route.endpoint.name,
        logger: _requestLogger(request),
        traceId: request.meta.traceId,
        traceparent: trace.span.traceparent,
        tracestate: trace.span.tracestate,
        subject: ctx?.identity?.subject,
        deadline: request.meta.deadline,
      );

  /// Marks each of the [left] effects as failed, because the deadline of the [request] passed. The relay delivers
  /// them.
  void _skipLate(RawRequest request, List<SettledEffect> left) {
    for (final skipped in left) {
      skipped._status = .failed;
    }
    _logger.warn(
      'The deadline passed before the eager effects were delivered. The relay delivers them.',
      fields: {
        'requestId': request.meta.requestId,
        'effectIds': [for (final skipped in left) skipped.record.effectId],
      },
    );
  }

  /// Delivers each eager outbox effect in [settled], one at a time. Each effect gets its own work from [unit].
  ///
  /// This is the after-response work of the request. For each effect, this method does these steps:
  ///
  /// 1. Begins a work.
  /// 2. Runs the handler of the effect with the dependencies of the work.
  /// 3. If the handler gives `Pass`, records the entry as delivered in the outbox, and commits the work.
  ///
  /// If a step fails or throws, the work rolls back and the app writes a warning to the log. The entry stays
  /// pending, and the relay delivers it later.
  ///
  /// If the deadline of the request passed, this method does not start the next effect. The remaining entries stay
  /// pending for the relay. For example, a Lambda runtime stops to wait before the deadline, and the work can then

  /// continue in a later invocation. This method does not throw.
  Future<void> _dispatch(
    List<SettledEffect> settled,
    UnitOfWork<R, D> unit,
    R root,
    RawRequest request,
    SpanContext span,
  ) async {
    for (final (index, effect) in settled.indexed) {
      if (request.meta.deadline case final deadline? when !DateTime.now().toUtc().isBefore(deadline)) {
        _skipLate(request, settled.skip(index).toList());
        return;
      }
      final record = effect.record;
      final route = effectRegistry.routeFor(record.effect)!;
      Work<D>? open;
      Object? failure;
      try {
        switch (await unit.begin(root, requestId: request.meta.requestId)) {
          case Fail(:final issues):
            failure = _logger.redaction.codes(issues);
          case Pass(value: final begun):
            open = begun;
            final ctx = EffectContext(
              effectId: record.effectId,
              type: route.name,
              requestId: request.meta.requestId,
              traceId: request.meta.traceId,
              traceparent: span.traceparent,
              tracestate: span.tracestate,
              recordedAt: record.recordedAt,
              deadline: request.meta.deadline,
              logger: _requestLogger(request),
            );
            final done = await Work.runIn(begun, () async {
              if (await route.handle(record.effect, ctx, begun.deps) case Fail(:final issues)) {
                return Fail<void>(issues);
              }
              return _outbox!(begun.deps).delivered(record.effectId);
            }, onRefused: (work, refusal) => _logRefused(request, work, refusal));
            if (done case Fail(:final issues)) {
              failure = _logger.redaction.codes(issues);
            } else {
              // A work that tried to commit does not roll back.
              open = null;
              if (await begun.commit() case Fail(:final issues)) failure = _logger.redaction.codes(issues);
            }
        }
      } on Object catch (error) {
        failure = '$error';
      }
      if (open != null) {
        try {
          await open.rollback();
        } on Object catch (error) {
          failure = failure == null ? 'rollback: $error' : '$failure; rollback: $error';
        }
      }
      effect._status = failure == null ? .delivered : .failed;
      if (failure == null) continue;
      _logger.warn(
        'An eager effect was not delivered after the response. The relay delivers it.',
        fields: {
          'requestId': request.meta.requestId,
          'effectId': record.effectId,
          'type': route.name,
          'failure': failure,
        },
      );
    }
  }

  /// Runs the handler of each effect in [settled], one at a time, with the dependencies outside the unit of work.
  ///
  /// This is the after-response work of the request. It is best effort. If a handler gives a `Fail` or throws, the
  /// app writes an error to the log and drops the effect. This method does not throw.
  Future<void> _deliver(List<SettledEffect> settled, R root, RawRequest request, EffectOrigin origin) {
    final byId = {for (final effect in settled) effect.record.effectId: effect};
    return _settler.deliver(
      origin,
      [for (final effect in settled) effect.record],
      deps: () => _effectDeps!(root),
      thrown: (error, stackTrace) => _logThrown(request, error, stackTrace, afterResponse: true),
      settled: (record, {required delivered}) => byId[record.effectId]!._status = delivered ? .delivered : .failed,
    );
  }

  /// The issues of the node that decided the status of [trace], or `null` if that node has no issues.
  static Issues? _issuesOf(DecisionTrace trace) {
    for (final step in trace.steps.reversed) {
      if (step case NodeVisited(:final node, :final issues) when node == trace.terminalNode) return issues;
    }
    return null;
  }

  /// Writes a call that a work refused to the log as an error, with the id of the work and of the [request].
  ///
  /// The [request] is the request of the zone of the call. For `WorkMismatch`, it is not the request of the work.
  void _logRefused(RawRequest request, Work<Object?> work, IssueKind refusal) {
    _logger.error(
      'A store used a unit of work that is closed or that is not of its request.',
      fields: {'requestId': request.meta.requestId, 'workId': work.id, 'issue': refusal.code},
    );
  }

  /// Rolls back the work [begun], and records the step in the [trace].
  ///
  /// If the rollback fails, the app writes an error to the log. The response does not change.
  Future<void> _rollback(Work<D> begun, RawRequest request, TraceRecorder trace) async {
    final rolledBack = await begun.rollback();
    trace.work(.rollback, workId: begun.id, issues: rolledBack.issuesOrNull);
    if (rolledBack case Fail(:final issues)) {
      _logger.error(
        'The unit of work did not roll back. The response does not change.',
        fields: {'requestId': request.meta.requestId, 'workId': begun.id, 'issues': _logger.redaction.codes(issues)},
      );
    }
  }

  /// Runs the REQUEST, ACCEPT and PROCESS phases of the request, with the [deps] of the request.
  Future<Handled> _processWith(
    Exchange<R> exchange,
    Route<Object?, D> route,
    AcceptHeader accept,
    D deps, {
    void Function(RequestContext ctx)? opened,
    void Function(_KeyClaim claim)? claimed,
  }) async {
    final request = exchange.request;
    final parameters = exchange.pathParameters;
    final trace = exchange.trace;
    Handled halt(Node node, Answer answer, Issues issues, {int? status, List<String> challenges = const []}) {
      trace.visit(node, answer, issues: issues);
      return _reject(request, trace, node, issues, accept: accept, status: status, challenges: challenges);
    }

    if (_crossSite(request, route) case (final issue,)) {
      if (issue != null) return halt(.isCrossSiteWrite, .yes, Issues.of(issue));
      trace.visit(.isCrossSiteWrite, .no);
    }
    final handler = route.create(deps);
    final Identity? identity;
    final (authorized, challenges) = await _authorize(request, route, deps, trace);
    switch (authorized) {
      case Fail(:final issues):
        return halt(.isAuthorized, .fail, issues, challenges: challenges);
      case Pass(:final value):
        identity = value;
    }

    final endpoint = route.endpoint;
    final requestFlags = await _requestFlags(identity, endpoint, request, trace);
    if (endpoint.flag case final flag?) {
      if (!requestFlags.isOn(flag)) return halt(.isFeatureOn, .no, Issues.single(const NotFound('route')));
      trace.visit(.isFeatureOn, .yes);
    }
    final limit = endpoint.maxBodyBytes ?? security.limits.bodyBytes;
    final length = request.body.contentLength;
    if (length != null && length > limit) {
      return halt(.isContentTooLarge, .yes, Issues.single(PayloadTooLarge(limit)), status: 413);
    }
    trace.visit(.isContentTooLarge, .no);

    final contentType = request.header('content-type');
    final hasBody = length == null ? contentType != null : length > 0;
    if (!hasBody || endpoint.incoming.body == .none) {
      trace.visit(.isContentTypeAccepted, .skipped);
    } else if (_unsupported(contentType, endpoint.consumes) case final unsupported?) {
      return halt(.isContentTypeAccepted, .no, unsupported);
    } else {
      trace.visit(.isContentTypeAccepted, .yes);
    }

    final _Content content;
    switch (await _fromContent(
      request,
      endpoint,
      parameters,
      limit,
      version: '${exchange.version}',
      subject: identity?.subject,
    )) {
      // The client did not send the whole body. Close the connection after the `408`, as RFC 9110 tells.
      case Fail(:final issues) when issues.any((issue) => issue.kind is RequestTimedOut):
        return halt(.fromContent, .fail, issues).withHeader('connection', 'close');
      case Fail(:final issues):
        return halt(.fromContent, .fail, issues);
      case Pass(:final value):
        content = value;
        trace.visit(.fromContent, .pass);
    }
    _noteDeprecations(endpoint, content.parts, exchange.version, trace);
    final incoming = content.incoming;
    final ctx = RequestContext(
      requestId: request.meta.requestId,
      endpoint: endpoint,
      identity: identity,
      deadline: request.meta.deadline,
      headers: request.headers,
      version: exchange.version,
      effects: Effects(clock: clock.now),
      trace: trace,
      logger: _requestLogger(request, endpoint: endpoint, version: exchange.version),
      flags: requestFlags,
    );
    // A retry after a concurrent update runs this step again. Count the late limits one time for each request.
    final counted = _lateCounted[trace] ?? false;
    _lateCounted[trace] = true;
    if (!counted) {
      final lateLimits = rateLimits.of(endpoint).where((limit) => !checksEarly(limit)).toList();
      final late = rateLimitChecks(
        lateLimits,
        app: rateLimits,
        endpoint: endpoint,
        request: request,
        parts: content.parts,
        ctx: ctx,
      );
      final slots = concurrentBuckets(lateLimits, app: rateLimits, endpoint: endpoint, request: request, ctx: ctx);
      if (await _rateLimit(late, request, trace, declared: lateLimits.isNotEmpty, slots: slots)
          case (final issues, final answer)?) {
        return halt(.isRateLimited, answer, issues);
      }
    }

    if (endpoint.preconditions == .none) {
      trace.visit(.isPreconditionRequired, .skipped);
    } else if (handler is ActionHandler) {
      // An action has no current representation, so the engine cannot compare `If-Match`. A precondition would then
      // protect nothing. `App.build` cannot see the kind of handler that a factory makes, so the engine refuses it
      // here.
      final issue = Unexpected(
        StateError('The endpoint ${endpoint.name} has preconditions, but its handler is an ActionHandler.'),
      );
      return halt(.isPreconditionRequired, .fail, Issues.single(issue), status: 500);
    } else if (_missingPrecondition(request, endpoint.preconditions) case final missing?) {
      return halt(.isPreconditionRequired, .yes, missing);
    } else {
      trace.visit(.isPreconditionRequired, .no);
    }

    opened?.call(ctx);
    // The gates run in this sequence: a caller with no authorization does not learn the state of the
    // payment.
    if (await _gate(() => handler.ensureAuthorized(incoming, ctx)) case final issues?) {
      return halt(.isForbidden, .fail, issues);
    }
    trace.visit(.isForbidden, .pass);
    if (await _gate(() => handler.ensurePaid(incoming, ctx)) case final issues?) {
      return halt(.isPaid, .fail, issues);
    }
    trace.visit(.isPaid, .pass);

    // The ACCEPT phase. A request with no `Accept` header accepts all media types.
    if (request.header('accept') == null) {
      trace
        ..visit(.hasAccept, .no)
        ..visit(.acceptMatches, .skipped);
    } else {
      trace.visit(.hasAccept, .yes);
      switch (codecs.negotiate(accept, strict: system.strictAccept)) {
        // A stream response has its own forms. The encoder chooses one of them.
        case Fail() when _acceptsStream(endpoint, codecs, accept):
          trace.visit(.acceptMatches, .yes);
        // The reply does not use a codec: a `Rendered` or a `RawPayload`. The reply encoder then makes the `406`
        // decision with the media types of the payload.
        case Fail() when _repliesWithoutCodec(endpoint):
          trace
            ..note('accept.deferred', 'the reply does not use a codec')
            ..visit(.acceptMatches, .skipped);
        case Fail(:final issues):
          return halt(.acceptMatches, .no, issues);
        case Pass(:final value) when value.matched:
          trace.visit(.acceptMatches, .yes);
        case Pass(:final value):
          // No codec agrees, and the policy is not strict. The response uses the fallback codec.
          trace
            ..note('accept.fallback', '${value.mediaType}')
            ..visit(.acceptMatches, .no);
      }
    }
    // The language of the messages. A language that the app does not have gives the default, never a 406.
    if (request.header('accept-language') == null) {
      trace.visit(.hasAcceptLanguage, .no);
    } else {
      trace
        ..visit(.hasAcceptLanguage, .yes)
        ..note('language', _languageOf(request).$1);
    }

    if (_explaining[trace] ?? false) {
      // A dry run stops here. A claim of a key writes to the store, and the handler can change data.
      if (endpoint.idempotency.usesKeys) trace.visit(.checkIdempotency, .skipped);
      trace.visit(.handle, .skipped);
      return Handled(const RawResponse(status: 204), trace.finish(status: 204, terminalNode: .handle));
    }

    final _KeyClaim? claim;
    switch (await _checkIdempotency(endpoint, content, identity, deps, trace, version: '${exchange.version}')) {
      case (final issues?, _, _):
        final rejected = halt(.checkIdempotency, .fail, issues);
        if (issues.first.kind is! IdempotencyInProgress) return rejected;
        // The first request still runs. The client can send the same request again soon.
        return Handled(
          RawResponse(
            status: rejected.response.status,
            headers: rejected.response.headers.set('Retry-After', 1),
            body: rejected.response.body,
          ),
          rejected.trace,
        );
      case (_, final stored?, _):
        return _replay(request, stored, accept, trace);
      case (_, _, final fresh):
        claim = fresh;
        if (fresh != null) claimed?.call(fresh);
    }

    // The paths of `?fields=`. The parse of the request already refused a path that the endpoint does not allow.
    final chosen = _chosenFields(request, endpoint);
    final selected = SelectedFields(chosen.included, excluded: chosen.excluded);
    final Reply reply;
    // The node that made the reply, and the node that decides the status of a success.
    var replied = Node.handle;
    var terminal = Node.toContent;
    // The validators of a resource that the handler found. A success of `GET` or `HEAD` gets them.
    var validators = const Headers.empty();
    switch (handler) {
      case ActionHandler():
        reply = await handler.handle(incoming, ctx);
      // The RETRIEVE phase.
      case ResourceHandler():
        switch (await handler.load(incoming, ctx)) {
          case LookupFailed(:final issues):
            return halt(.missing, .fail, issues);
          case Missing(:final kind?):
            return halt(.missing, .yes, Issues.single(kind));
          case Missing():
            trace.visit(.missing, .yes);
            // `If-Match` needs a current representation, so a resource that is not there fails it (RFC 9110).
            if (_has(request, 'if-match')) {
              return halt(.hasIfMatch, .fail, _preconditionFailed('If-Match'));
            }
            replied = .handleMissing;
            reply = await handler.handleMissing(incoming, ctx);
          case Moved(:final to, :final permanent, :final preserveMethod):
            trace.visit(.missing, .no);
            terminal = permanent ? .movedPermanently : .movedTemporarily;
            replied = terminal;
            reply = Reply.moved(to, permanent: permanent, preserveMethod: preserveMethod);
          case GoneLookup(:final kind):
            trace.visit(.missing, .no);
            return halt(.gonePermanently, .yes, Issues.single(kind ?? const Gone('resource')));
          case Found(:final value):
            trace.visit(.missing, .no);
            if (await _gate(() => handler.ensureAuthorizedFor(incoming, value, ctx)) case final issues?) {
              return halt(.isForbidden, .fail, issues);
            }
            // The PRECONDITION phase.
            // A selection of fields is another representation, so it has another entity tag.
            final etag = switch (handler.etag(value)) {
              final tag? => selected.etag(tag),
              null => null,
            };
            final lastModified = handler.lastModified(value);
            validators = _validators(etag, lastModified);
            if (_ifMatch(request, etag, lastModified, trace) case (final node, final issues)?) {
              return halt(node, .fail, issues);
            }
            switch (_ifNoneMatch(request, etag, lastModified, trace)) {
              case (final node, final Issues issues)?:
                return halt(node, .fail, issues);
              case (final node, _)?:
                return _notModified(node, validators, trace);
              case null:
            }
            replied = .handleFound;
            reply = await handler.handleFound(incoming, value, ctx);
        }
    }
    switch (reply) {
      case Reject(:final issues, :final status):
        return halt(replied, .fail, issues, status: status);
      case Respond():
        trace.visit(replied, .pass);
    }
    if (_versionMismatch(endpoint, reply, ctx.version) case final issues?) {
      return halt(.toContent, .fail, issues);
    }
    Reply sent = reply;
    if (reply case Respond(payload: final Paged<Object?> paged, :final headers)) {
      switch (_signPage(paged, request, ctx)) {
        case Fail(:final issues):
          return halt(.toContent, .fail, issues);
        case Pass(value: (final payload, final link)):
          sent = Reply.ok(payload, headers: link == null ? headers : headers.set('link', link));
      }
    }
    if (terminal == .toContent) terminal = _visitResponseNodes(reply, trace);
    final encoded = _encoder.encode(
      sent,
      accept: accept,
      requestId: request.meta.requestId,
      messages: _languageOf(request).$2,
      streamFailed: (issues) => _logStreamFailed(issues, request, endpoint),
      fields: SelectedFields(selected.paths, excluded: selected.excluded, inItems: reply.payload is Paged<Object?>),
    );

    var response = encoded.response;
    // The handler can give the entity tag of the whole resource. The selected fields have their own tag.
    if (response.isSuccess && !selected.isAll) {
      if (response.headers.first('etag') case final etag?) {
        response = RawResponse(
          status: response.status,
          headers: response.headers.set('etag', selected.etag(etag)),
          body: response.body,
        );
      }
    }
    // A success of another method, for example `PUT`, can change the resource. Then the validators of the loaded
    // resource are old. Thus only `GET` and `HEAD` get them. A handler that changes the resource sets the new ones.
    if (response.isSuccess && (request.method == HttpMethod.get || request.method == HttpMethod.head)) {
      for (final name in ['etag', 'last-modified']) {
        if (validators.first(name) case final value? when !response.headers.contains(name)) {
          response = RawResponse(
            status: response.status,
            headers: response.headers.add(name, value),
            body: response.body,
          );
        }
      }
    }
    // A download answers `Range` after the conditional requests. A `304` or a `412` stopped before this step.
    if (sent case Respond(:final RawPayload payload) when encoded.issues == null) {
      switch (await answerRange(request, response, payload)) {
        case Fail(:final issues):
          return halt(.toContent, .fail, issues);
        case Pass(value: (final ranged, final note)):
          if (note != null) trace.note('range', note);
          response = ranged;
      }
    }
    if (encoded.logged case final logged?) _logSent(logged, request, endpoint, trace);
    if (claim != null && encoded.issues == null) claim.response = _storable(endpoint, sent, encoded, response);
    trace.visit(.toContent, encoded.issues == null ? .pass : .fail, issues: encoded.issues);
    return Handled(
      response,
      trace.finish(status: response.status, terminalNode: encoded.issues == null ? terminal : .toContent),
      streamed: encoded.streamed,
    );
  }

  /// Visits the nodes of the RESPONSE phase in the sequence of the diagram, and gives the node that decides the status.
  ///
  /// The status of the [reply] gives the answers:
  ///
  /// 1. `is_done` is `no` for a `202`, and the visits stop.
  /// 2. `see_other` is `yes` for a `303`, and the visits stop.
  /// 3. `has_multiple_choices` is `yes` for a `300`.
  ///
  /// If no node stops the visits, the node is `to_content`.
  static Node _visitResponseNodes(Respond reply, TraceRecorder trace) {
    for (final (node, stops) in [
      (Node.isDone, reply.status == 202),
      (Node.seeOther, reply.status == 303),
      (Node.hasMultipleChoices, reply.status == 300),
    ]) {
      final answer = node == .isDone ? (stops ? Answer.no : Answer.yes) : (stops ? Answer.yes : Answer.no);
      trace.visit(node, answer);
      if (stops) return node;
    }
    return .toContent;
  }

  /// Signs the cursors of [paged], and makes the value of the `Link` header.
  ///
  /// Each cursor is bound to the endpoint, the version, the sort and the filters of [request], and the subject of
  /// the caller. A link is the path and the query of [request], with the new cursor and with no `offset`. The other
  /// parameters do not change. If there is no next and no previous page, the link is `null`.
  Checked<(Payload, String?)> _signPage(Paged<Object?> paged, RawRequest request, RequestContext ctx) {
    final page = paged.page;
    // The parse step decoded the same query, so this decode passes.
    final query = decodeQuery(request.uri).valueOrNull ?? const <String, List<String>>{};
    final cursors = Cursors(
      paging,
      endpoint: ctx.endpoint.name,
      version: '${ctx.version}',
      subject: ctx.identity?.subject,
    );
    final normal = normalQuery(page.request.sort, query);
    Checked<String?> sign(List<Object?>? keys, PageDirection direction) =>
        keys == null ? const Pass(null) : cursors.sign(query: normal, direction: direction, keys: keys);
    final next = sign(page.next, .forward);
    final prev = sign(page.prev, .backward);
    final issues = [...?next.issuesOrNull, ...?prev.issuesOrNull];
    if (Issues.tryOf(issues) case final found?) {
      return Fail(found);
    }
    String link(String cursor, String rel) {
      final uri = Uri(path: request.uri.path, queryParameters: {...query, 'cursor': cursor}..remove('offset'));
      return '<$uri>; rel="$rel"';
    }

    final (nextCursor, prevCursor) = (next.valueOrNull, prev.valueOrNull);
    final links = [
      if (nextCursor != null) link(nextCursor, 'next'),
      if (prevCursor != null) link(prevCursor, 'prev'),
    ];
    return Pass((paged.signed(next: nextCursor, prev: prevCursor), links.isEmpty ? null : links.join(', ')));
  }

  /// Checks the contract of the payload of [reply] with `ResponseSpec.byVersion`.
  ///
  /// If the response of the status is by version, the payload must have the contract of the [version]. Otherwise
  /// gives a `ContractViolation` with the name of the expected contract. For a different response, gives `null`.
  static Issues? _versionMismatch(Endpoint<Object?> endpoint, Reply reply, ApiVersion version) {
    if (reply case Respond(:final status, payload: Contracted(:final contract))) {
      final spec = endpoint.responses[status];
      if (spec == null || !spec.isByVersion) return null;
      final expected = spec.contractFor(version);
      if (expected?.name == contract.name) return null;
      return Issues.single(
        ContractViolation(expected?.name ?? 'none in the version $version', direction: .outgoing),
        hint: Because(
          'The response $status of ${endpoint.name} in the version $version has the contract ${contract.name}.',
        ),
      );
    }
    return null;
  }

  /// Adds the issues of the idempotency declaration of [endpoint] to [startup].
  static void _checkDeclaration(
    Endpoint<Object?> endpoint,
    IdempotencyPolicy policy,
    SecurityPolicy security,
    StartupIssues startup, {
    required bool hasStore,
    required bool hasWork,
  }) {
    final declaration = endpoint.idempotency;
    final name = endpoint.name;
    if (policy.requireDeclaration &&
        declaration.mode == .none &&
        (endpoint.method == HttpMethod.post || endpoint.method == HttpMethod.patch)) {
      startup.route(
        name,
        const Required(),
        'a ${endpoint.method.value} endpoint must declare its idempotency. Give Idempotency.required, '
        'Idempotency.optional, or Idempotency.notApplicable with a reason.',
      );
    }
    if (!declaration.usesKeys) return;
    if (declaration.key is BodyKeySource && endpoint.incoming.body == .none) {
      startup.route(
        name,
        const Inconsistent(['incoming.body', 'idempotency.key'], 'body_key_needs_body'),
        'the idempotency key comes from the body (${declaration.key}), but the endpoint takes no body.',
      );
    }
    if (endpoint.method == HttpMethod.query) {
      startup.route(
        name,
        const Inconsistent(['method', 'idempotency'], 'query_takes_no_keys'),
        'a QUERY endpoint is idempotent, so it takes no idempotency keys. Give Idempotency.none.',
      );
    }
    if (!hasWork) {
      startup.route(
        name,
        const Inconsistent(['work', 'idempotency'], 'idempotency_needs_work'),
        'the endpoint uses idempotency keys, which need a unit of work, but the app has none. Give App.build a work.',
      );
    }
    if (!hasStore) {
      startup.route(
        name,
        const Required(),
        'the endpoint uses idempotency keys, but the app has no store. Give App.build an idempotency function.',
      );
    }
    if (declaration.scope.usesCaller && endpoint.authentication != .required) {
      startup.route(
        name,
        const Inconsistent(['authentication', 'idempotency.scope'], 'anonymous_idempotency_needs_scope'),
        'an anonymous caller has no subject, so a key would be shared by all callers. Give the declaration a '
        'scope, for example IdempotencyScope.by(clientIdOf, name: "client_id").',
      );
    }
    final timeout = security.limits.timeoutsOf(endpoint).request!;
    if (policy.lease <= timeout) {
      startup.route(
        name,
        const Inconsistent(['idempotency.policy.lease', 'timeout'], 'lease_not_longer_than_timeout'),
        'the lease of a claim (${policy.lease}) must be longer than the timeout of the endpoint ($timeout). If '
        'not, a retry can claim the key while the first request still runs.',
      );
    }
  }

  /// The `check_idempotency` node. Claims the idempotency key of the request in the store.
  ///
  /// The result has issues for a `409` or a `422`, a stored response for a replay, or neither if the request
  /// continues. The node records its answer, except a `fail`. The caller records the `fail` with the issues. The
  /// fingerprint has the API [version] of the exchange.
  Future<(Issues?, StoredResponse?, _KeyClaim?)> _checkIdempotency(
    Endpoint<Object?> endpoint,
    _Content content,
    Identity? identity,
    D deps,
    TraceRecorder trace, {
    required String version,
  }) async {
    final key = content.key;
    if (key == null) {
      trace.visit(.checkIdempotency, .skipped);
      return (null, null, null);
    }
    final store = _idempotency?.call(deps);
    final scoped = idempotencyScopedKeyOf(endpoint, content.parts, key, identity: identity);
    if (store == null || scoped == null) {
      // `App.build` makes sure that a store and a subject exist. Thus this is an error of the app.
      return (Issues.single(const Internal()), null, null);
    }
    // The version is a part of the request. A retry with another version is another request, so it gets `422`.
    final fingerprint = idempotencyFingerprint(endpoint, content.parts, version: version);
    final claim = await store.claim(scoped, fingerprint, lease: idempotencyPolicy.lease);
    final at = endpoint.idempotency.key.at;
    switch (claim) {
      case Fail(:final issues):
        return (issues, null, null);
      case Pass(value: Fresh()):
        trace
          ..note('idempotency', 'fresh')
          ..visit(.checkIdempotency, .pass);
        return (null, null, _KeyClaim(store, scoped, endpoint.idempotency.retention));
      case Pass(value: Replay(:final response)):
        trace
          ..note('idempotency', 'replay')
          ..visit(.checkIdempotency, .yes);
        return (null, response, null);
      case Pass(value: InProgress()):
        return (Issues.single(const IdempotencyInProgress(), at: at), null, null);
      case Pass(value: KeyReused()):
        return (Issues.single(const IdempotencyKeyReused(), at: at), null, null);
    }
  }

  /// The headers that a replay sends again, if the response has them. The endpoint can add more with
  /// `ResponseSpec.headers`.
  static const _replayedHeaders = {'location', 'etag', 'last-modified', 'api-version', 'content-location'};

  /// The response that the store keeps for a replay, or `null` if the engine does not keep it.
  ///
  /// The engine keeps only a `2xx`. It does not keep a `RawPayload` or a `Rendered` payload, because a replay cannot
  /// encode its bytes again for another `Accept`.
  static StoredResponse? _storable(Endpoint<Object?> endpoint, Reply reply, EncodedReply encoded, RawResponse sent) {
    if (sent.status < 200 || sent.status > 299) return null;
    if (reply case Respond(payload: RawPayload() || Rendered())) return null;
    final names = {..._replayedHeaders, ...?endpoint.responses[sent.status]?.headers.map((h) => h.toLowerCase())};
    final headers = sent.headers.resetAll([
      for (final MapEntry(:key) in sent.headers.entries)
        if (!names.contains(key.toLowerCase())) key,
    ]);
    return StoredResponse(status: sent.status, headers: headers, data: encoded.data, contract: encoded.contract);
  }

  /// The response of a replay: the [stored] status, headers and Data, encoded for the `Accept` of the request.
  ///
  /// The response has `Idempotent-Replayed: true`. The handler does not run, so it records no effects.
  Handled _replay(RawRequest request, StoredResponse stored, AcceptHeader accept, TraceRecorder trace) {
    var headers = stored.headers.set('Idempotent-Replayed', 'true');
    var body = EncodedBody.empty;
    if (stored.data != null || stored.contract != null) {
      final encoded = switch (codecs.negotiate(accept, strict: system.strictAccept)) {
        Pass(value: final negotiation) => negotiation.codec.encode(stored.data),
        Fail(:final issues) => Fail<EncodedBody>(issues),
      };
      switch (encoded) {
        case Fail(:final issues):
          trace.visit(.toContent, .fail, issues: issues);
          return _reject(request, trace, .toContent, issues, accept: accept);
        case Pass(:final value):
          body = value;
          headers = headers.reset('content-type').add('vary', 'Accept');
      }
    }
    final response = RawResponse(status: stored.status, headers: headers, body: body);
    return Handled(response, trace.finish(status: response.status, terminalNode: .checkIdempotency));
  }

  /// The `is_rate_limited` node for the [checks]. Gives `null` if the request passes, or the issues and the answer
  /// of a refused request.
  ///
  /// If the endpoint [declared] no limit for this node, the trace does not show the node. If it declared limits, but
  /// the request has no value for their keys, the answer is `skipped`.
  ///
  /// If the store fails, the strictest `RateLimitFailure` of the limits applies. `deny` gives `503`. `local` counts
  /// in the memory of this app. `allow` lets the request continue. A failed store gives a warning in the log.
  ///
  /// After the store, the request takes a slot of each `concurrent` limit in [slots]. See [_enterSlots].
  Future<(Issues, Answer)?> _rateLimit(
    List<(RateLimit, RateLimitCheck)> checks,
    RawRequest request,
    TraceRecorder trace, {
    required bool declared,
    List<(RateLimit, String)> slots = const [],
  }) async {
    if (checks.isEmpty && slots.isEmpty) {
      if (declared) trace.visit(.isRateLimited, .skipped);
      return null;
    }
    if (checks.isEmpty) return _enterSlots(slots, trace);
    final now = rateLimits.clock.now();
    final headers = _rates[trace];
    final list = [for (final (_, check) in checks) check];
    var decided = await _rateStore.consume(list, now: now);
    if (decided case Fail(:final issues)) {
      final modes = {for (final (limit, _) in checks) limit.onStoreFailure ?? rateLimits.onStoreFailure};
      trace.note('rate_limit.store_failed', _logger.redaction.codes(issues).first);
      _logger.warn(
        'The rate limit store failed.',
        fields: {'requestId': request.meta.requestId, 'issues': _logger.redaction.codes(issues)},
      );
      if (modes.contains(RateLimitFailure.deny)) {
        // The client can try again after the shortest window.
        final wait = list.map((check) => check.windowAt(now)).reduce((a, b) => a < b ? a : b);
        headers?.retryAfter = wait;
        return (Issues.single(Unavailable(retryAfter: wait)), Answer.fail);
      }
      if (modes.contains(RateLimitFailure.local)) decided = await _localRates.consume(list, now: now);
    }
    if (decided case Pass(:final value)) headers?.states.addAll(value.states);
    if (decided case Pass(value: Limited(:final policy, :final retryAfter))) {
      headers
        ?..refused = (policy, retryAfter)
        ..retryAfter = retryAfter;
      final (limit, check) = checks.firstWhere((pair) => pair.$2.policy == policy);
      trace.note('rate_limit.policy', policy);
      final kind = limit.kind == .quota
          ? QuotaExceeded(policy: policy, limit: check.limit, resetsAt: now.add(retryAfter))
          : RateLimited(policy: policy, limit: check.limit, window: check.windowAt(now), retryAfter: retryAfter);
      return (Issues.single(kind), Answer.yes);
    }
    return _enterSlots(slots, trace);
  }

  /// Takes a slot of each `concurrent` limit in [slots] for the request of [trace]. If the request gets each slot,
  /// records the answer `no` of `is_rate_limited`.
  ///
  /// If no slot is free, the request waits in the queue of the limit. If the queue is full, or the wait ends, the
  /// engine refuses the request with `Retry-After`:
  ///
  /// - A limit by endpoint gives `503` with `Unavailable`. The endpoint is full, and the caller did nothing wrong.
  /// - A limit by a key of the caller gives `429` with `RateLimited`. The caller sends too many requests at the
  ///   same time.
  ///
  /// The request keeps its slots until the response ends. See [_freeSlots].
  Future<(Issues, Answer)?> _enterSlots(List<(RateLimit, String)> slots, TraceRecorder trace) async {
    for (final (limit, bucket) in slots) {
      final lease = _leases[trace] ??= ConcurrencyLease();
      final name = limit.name!;
      switch (await _concurrency.enter(lease, limit, bucket, endpoint: trace.endpoint ?? '')) {
        case .now:
          break;
        case .afterWait:
          trace.note('rate_limit.queued', name);
        case .refused:
          final wait = limit.wait!;
          _rates[trace]?.retryAfter = wait;
          trace.note('rate_limit.policy', name);
          final kind = limit.key == .endpoint
              ? Unavailable(retryAfter: wait)
              : RateLimited(policy: name, limit: limit.limit!, window: wait, retryAfter: wait);
          return (Issues.single(kind), Answer.yes);
      }
    }
    trace.visit(.isRateLimited, .no);
    return null;
  }

  /// The `is_overloaded` node for the request of [trace] on [route]. Gives the issues of a refused request, or
  /// `null` if the request continues.
  ///
  /// If `RequestLimits.inFlight` is `null`, the node does nothing, and the trace does not show it. A route with
  /// `Route.neverShed` gets the answer `skipped`. Else, if the process has fewer requests in flight than the limit,
  /// the request takes a slot until its response ends. See [_freeSlots]. If not, the engine refuses the request at
  /// once with `Unavailable`. There is no queue.
  Issues? _shed(Route<Object?, D> route, TraceRecorder trace) {
    final max = security.limits.inFlight;
    if (max == null) return null;
    if (route.neverShed) {
      trace.visit(.isOverloaded, .skipped);
      return null;
    }
    if (_processInFlight >= max) {
      trace.note('in_flight.limit', max);
      return Issues.single(Unavailable(retryAfter: security.limits.inFlightRetryAfter));
    }
    void count(int change) {
      _processInFlight += change;
      try {
        observability.metrics.record(StandardMetrics.serverInFlightOf(_processInFlight));
      } on Object {
        // Drop the measurement. A metric must not change the response.
      }
    }

    count(1);
    (_leases[trace] ??= ConcurrencyLease()).hold(() => count(-1));
    trace.visit(.isOverloaded, .no);
    return null;
  }

  /// Releases the slots of the `concurrent` limits and of `RequestLimits.inFlight` for the request of [trace] when
  /// the response of [result] ends.
  ///
  /// If the body is a stream, the slots stay taken until the stream ends, the client stops the stream, or the stream gives an
  /// error. Else the engine releases the slots now. A `HEAD` response has no bytes, so its slots are free now.
  Handled _freeSlots(RawRequest request, TraceRecorder trace, Handled result) {
    final lease = _leases[trace];
    if (lease == null) return result;
    final response = result.response;
    final body = response.body;
    final stream = body.stream;
    if (stream == null || request.method == HttpMethod.head) {
      lease.close();
      return result;
    }
    Stream<List<int>> freed() async* {
      try {
        yield* stream;
      } finally {
        lease.close();
      }
    }

    return Handled(
      RawResponse(
        status: response.status,
        headers: response.headers,
        body: EncodedBody.stream(
          freed(),
          contentType: body.contentType,
          contentEncoding: body.contentEncoding,
          fixesMediaType: body.fixesMediaType,
          length: body.length,
        ),
      ),
      result.trace,
      afterResponse: result.afterResponse,
      effects: result.effects,
      streamed: result.streamed,
      writeTimeout: result.writeTimeout,
    );
  }

  /// The `is_authorized` node. Gives a `Fail` with the issues for `401` or `403`, or a `Pass` with the identity of
  /// the caller. The identity is `null` for an anonymous caller. The second value is the `WWW-Authenticate` values
  /// of the authenticator.
  ///
  /// The node records its answer, except a `fail`. The caller records the `fail` with the issues. If the
  /// authenticator refused a credential with `AuthenticationInvalid`, the trace gets the note `auth.reason`.
  /// Checks a write from another site (see `CrossSiteWrites`).
  ///
  /// Gives `null` if the check does not apply to the [request] and the [route]. Else gives a record with the issue,
  /// or with `null` if the request passes.
  (Issue?,)? _crossSite(RawRequest request, Route<Object?, D> route) {
    final endpoint = route.endpoint;
    if (const {'GET', 'HEAD', 'OPTIONS', 'TRACE'}.contains(request.method.value)) return null;
    if (endpoint.authentication == .none || security.crossSite.exempt.contains(endpoint.name)) return null;
    final reads = route.authenticator ?? authenticator;
    // An authenticator can also implement `ReadsCookies`. The check is not always false.
    // ignore: avoid-unrelated-type-assertions
    if (reads case ReadsCookies(readsCookies: true)) return (security.crossSite.check(request, cors: security.cors),);
    return null;
  }

  Future<(Checked<Identity?>, List<String>)> _authorize(
    RawRequest request,
    Route<Object?, D> route,
    D deps,
    TraceRecorder trace,
  ) async {
    final endpoint = route.endpoint;
    if (endpoint.authentication == .none) {
      trace.visit(.isAuthorized, .skipped);
      return (const Pass<Identity?>(null), const <String>[]);
    }
    final outcome = await (route.authenticator ?? authenticator).authenticate(request, deps);
    switch (outcome) {
      case Refused(:final issues, :final challenges):
        for (final issue in issues) {
          if (issue.kind case AuthenticationInvalid(:final reason)) trace.note('auth.reason', reason);
        }
        return (Fail<Identity?>(issues), challenges);
      case Anonymous(:final challenges) when endpoint.authentication == .required:
        return (Fail<Identity?>(Issues.single(const AuthenticationRequired())), challenges);
      case Anonymous():
        trace.visit(.isAuthorized, .pass);
        return (const Pass<Identity?>(null), const <String>[]);
      case Authenticated(:final identity):
        if (_stale(endpoint.access, identity) case final maxAge?) {
          trace.note('auth.reason', 'stale');
          return (
            Fail<Identity?>(Issues.single(InsufficientUserAuthentication(maxAge))),
            ['Bearer error="insufficient_user_authentication", max_age=${maxAge.inSeconds}'],
          );
        }
        final denied = _deniedAccess(endpoint.access, identity);
        if (Issues.tryOf(denied) case final found?) return (Fail<Identity?>(found), const <String>[]);
        trace
          ..note('auth.subject', identity.subject)
          ..visit(.isAuthorized, .pass);
        return (Pass<Identity?>(identity), const <String>[]);
    }
  }

  /// Writes the `ContractViolation` of a payload that the app sent with `OutgoingPolicy.logAndSend` to the log, as
  /// an error. The trace gets the note `contract.logged` with the name of the contract.
  ///
  /// The log has the codes and the pointers of the causes, but not the values.
  /// Writes the [issues] of a stream that ended with a problem item to the log, as an error.
  ///
  /// The status of the response is sent already, so the log is the only record of the failure.
  void _logStreamFailed(Issues issues, RawRequest request, Endpoint<Object?> endpoint) {
    _requestLogger(request, endpoint: endpoint).error(
      'The stream ended with a problem item.',
      fields: {
        'issues': [for (final issue in issues) '$issue'],
      },
    );
  }

  void _logSent(Issues logged, RawRequest request, Endpoint<Object?> endpoint, TraceRecorder trace) {
    final violation = logged.first;
    final contract = (violation.kind as ContractViolation).contract;
    trace.note('contract.logged', contract);
    _requestLogger(
      request,
      endpoint: endpoint,
    ).error(
      'The response does not agree with its contract. The app sent it.',
      fields: {
        'contract': contract,
        'causes': [for (final cause in violation.causes ?? const <Issue>[]) '$cause'],
      },
    );
  }

  /// The nodes `has_if_match` and `has_if_unmodified_since` for a resource with the [etag] and the [lastModified]
  /// time (RFC 9110, section 13.2.2).
  ///
  /// The method records the nodes that do not fail. If a precondition fails, it gives the node and the `412` issues.
  ///
  /// - `If-Match` uses the strong comparison. `*` matches each resource. A value that does not parse fails. The tag of
  ///   a compressed body, for example `"v1-gzip"`, also matches `"v1"`.
  /// - If there is no `If-Match`, `If-Unmodified-Since` fails if the resource changed after the date. A date that
  ///   does not parse, or a resource with no [lastModified] time, makes the engine ignore the header.
  static (Node, Issues)? _ifMatch(RawRequest request, String? etag, DateTime? lastModified, TraceRecorder trace) {
    if (_has(request, 'if-match')) {
      final value = request.headers.values('if-match').join(', ').trim();
      final current = etag == null ? null : EntityTag.parse(etag);
      final matches =
          value == '*' ||
          switch (EntityTag.parseList(value)) {
            final tags? => current != null && tags.any(current.strongMatchAnyCoding),
            null => false,
          };
      if (!matches) return (Node.hasIfMatch, _preconditionFailed('If-Match'));
      trace
        ..visit(.hasIfMatch, .pass)
        ..visit(.hasIfUnmodifiedSince, .skipped);
      return null;
    }
    trace.visit(.hasIfMatch, .no);
    if (!_has(request, 'if-unmodified-since')) {
      trace.visit(.hasIfUnmodifiedSince, .no);
      return null;
    }
    final date = parseHttpDate(request.header('if-unmodified-since')!);
    if (date == null || lastModified == null) {
      trace.visit(.hasIfUnmodifiedSince, .skipped);
      return null;
    }
    if (_wholeSeconds(lastModified).isAfter(date)) {
      return (Node.hasIfUnmodifiedSince, _preconditionFailed('If-Unmodified-Since'));
    }
    trace.visit(.hasIfUnmodifiedSince, .pass);
    return null;
  }

  /// The nodes `has_if_none_match` and `has_if_modified_since` for a resource with the [etag] and the [lastModified]
  /// time (RFC 9110, section 13.2.2).
  ///
  /// The method records the nodes that let the request continue, and then gives `null`. Else it gives the node and:
  ///
  /// - the `412` issues, if the method is not `GET` or `HEAD`.
  /// - `null` issues for a `304`.
  ///
  /// `If-None-Match` uses the weak comparison, and the tag of a compressed body also matches. `*` matches each
  /// resource. If the request has `If-None-Match`, the
  /// engine ignores `If-Modified-Since`. The engine uses `If-Modified-Since` only for `GET` and `HEAD`.
  static (Node, Issues?)? _ifNoneMatch(
    RawRequest request,
    String? etag,
    DateTime? lastModified,
    TraceRecorder trace,
  ) {
    final read = request.method == HttpMethod.get || request.method == HttpMethod.head;
    if (_has(request, 'if-none-match')) {
      final value = request.headers.values('if-none-match').join(', ').trim();
      final current = etag == null ? null : EntityTag.parse(etag);
      final matches =
          value == '*' ||
          switch (EntityTag.parseList(value)) {
            final tags? => current != null && tags.any(current.weakMatchAnyCoding),
            null => false,
          };
      if (matches) return (Node.hasIfNoneMatch, read ? null : _preconditionFailed('If-None-Match'));
      trace
        ..visit(.hasIfNoneMatch, .pass)
        ..visit(.hasIfModifiedSince, .skipped);
      return null;
    }
    trace.visit(.hasIfNoneMatch, .no);
    if (!_has(request, 'if-modified-since')) {
      trace.visit(.hasIfModifiedSince, .no);
      return null;
    }
    final date = parseHttpDate(request.header('if-modified-since')!);
    if (!read || date == null || lastModified == null) {
      trace.visit(.hasIfModifiedSince, .skipped);
      return null;
    }
    if (!_wholeSeconds(lastModified).isAfter(date)) return (Node.hasIfModifiedSince, null);
    trace.visit(.hasIfModifiedSince, .pass);
    return null;
  }

  /// The `304` response for a node of [_ifNoneMatch]. The response has the [validators] and no body.
  ///
  /// A `304` has the headers that a `200` has for the same request. Thus it also has `Vary: Accept`.
  static Handled _notModified(Node node, Headers validators, TraceRecorder trace) {
    trace.visit(node, .yes);
    final response = RawResponse(status: 304, headers: validators.add('vary', 'Accept'));
    return Handled(response, trace.finish(status: 304, terminalNode: node));
  }

  /// Gives [time] in UTC with no fractions of a second. An HTTP date has no fractions of a second.
  static DateTime _wholeSeconds(DateTime time) =>
      .fromMillisecondsSinceEpoch(time.millisecondsSinceEpoch ~/ 1000 * 1000, isUtc: true);

  /// Gives the [first] issues, and each issue of [second] with a code and a pointer that [first] does not have.
  ///
  /// A key in the body is also a field of the body contract. Thus a missing key gives one issue, not two.
  static Issues _withNew(Issues first, Issues second) {
    final known = {for (final issue in first) (issue.code, issue.at.pointer)};
    final added = [
      for (final issue in second)
        if (!known.contains((issue.code, issue.at.pointer))) issue,
    ];
    return switch (Issues.tryOf(added)) {
      final more? => first + more,
      null => first,
    };
  }

  /// Gives the pending operations of the `EnqueueJob` effects in [records] that start an operation, with the caller
  /// of [ctx].
  static List<StoredOperation> _pendingOperations(List<RecordedEffect> records, RequestContext? ctx) => [
    for (final record in records)
      if (record.effect case EnqueueJob(:final job, operation: true))
        StoredOperation(
          OperationStatus.pending(record.effectId, job, record.recordedAt),
          subject: ctx?.identity?.subject,
          tenant: ctx?.identity?.tenant,
          issuer: ctx?.identity?.issuer,
        ),
  ];

  /// Adds the [pending] operations to the store of [deps]. If the app has no store, gives a `Fail`.
  Future<Checked<void>> _addOperations(D deps, List<StoredOperation> pending) async {
    final make = operationsBuilder;
    if (make == null) return Fail(Issues.single(const Required(), at: IssuePath.root / 'operations'));
    final store = make(deps);
    for (final operation in pending) {
      if (await store.create(operation) case Fail(:final issues)) return Fail(issues);
    }
    return Checked.ok;
  }

  /// Gives the feature flags of the request: the current snapshot of [flags], for the caller and the [endpoint].
  ///
  /// If the source fails, each flag has its fallback, and the app logs a warning. The request does not fail.
  Future<RequestFlags> _requestFlags(
    Identity? identity,
    Endpoint<Object?> endpoint,
    RawRequest request,
    TraceRecorder trace,
  ) async {
    final context = FlagContext(
      subject: identity?.subject,
      tenant: identity?.tenant,
      endpoint: endpoint.name,
      requestId: request.meta.requestId,
    );
    final source = flags;
    if (source == null) return RequestFlags(.empty, context, note: trace.note);
    Checked<FlagSnapshot> read;
    try {
      read = await source.read();
    } on Object catch (error, stackTrace) {
      read = Fail(Issues.single(Unexpected(error, stackTrace)));
    }
    final snapshot = switch (read) {
      Pass(:final value) => value,
      Fail(:final issues) => () {
        _logger.warn('flags.read_failed', fields: {'requestId': request.meta.requestId, 'issues': issues.toString()});
        return FlagSnapshot.empty;
      }(),
    };
    return RequestFlags(snapshot, context, note: trace.note);
  }

  /// Gives [issues] with the issues of [selection], the paths of `?fields=`.
  static Issues _withSelection(Issues issues, Checked<ChosenFields> selection) => switch (selection) {
    Fail(issues: final more) => issues + more,
    Pass() => issues,
  };

  /// Gives the included and the excluded paths of `?fields=` of [request]. If [endpoint] allows no path, gives none.
  static ChosenFields _chosenFields(RawRequest request, Endpoint<Object?> endpoint) {
    if (!endpoint.fields.isAllowed) return .whole;
    final text = decodeQuery(request.uri).valueOrNull?[FieldSelection.parameter]?.join(',');
    return endpoint.fields.select(text).valueOrNull ?? .whole;
  }

  /// `true` if the request has the header [name] with a value that is not blank.
  static bool _has(RawRequest request, String name) => request.header(name)?.trim().isNotEmpty ?? false;

  /// The `412` issue for the [header].
  static Issues _preconditionFailed(String header) =>
      .single(PreconditionFailed(header), at: IssuePath.header / header.toLowerCase());

  /// The `ETag` header and the `Last-Modified` header for the [etag] and the [lastModified] time of a resource.
  static Headers _validators(String? etag, DateTime? lastModified) {
    var headers = const Headers.empty();
    if (etag != null) headers = headers.add('etag', etag);
    if (lastModified != null) headers = headers.add('last-modified', formatHttpDate(lastModified));
    return headers;
  }

  /// Runs a gate of the handler, and gives its issues, or `null` if it passed.
  static Future<Issues?> _gate(FutureOr<Checked<void>> Function() gate) async => (await gate()).issuesOrNull;

  /// The access issues of [identity] for [access]: the scopes that it does not have, and a kind of credential that
  /// the endpoint does not accept.
  /// Gives `Access.freshAuth` if the authentication of [identity] is older than it, or has no time. Else `null`.
  ///
  /// The caller must authenticate again (RFC 9470). The engine checks this before the scopes, because a newer
  /// credential can also have other scopes.
  static Duration? _stale(Access access, Identity identity) {
    final maxAge = access.freshAuth;
    if (maxAge == null) return null;
    final at = identity.authenticatedAt;
    if (at == null || DateTime.now().toUtc().difference(at) > maxAge) return maxAge;
    return null;
  }

  static List<Issue> _deniedAccess(Access access, Identity identity) => [
    if (!identity.scopes.containsAll(access.scopes))
      Issue(InsufficientScope([...access.scopes]..sort(), [...identity.scopes]..sort())),
    if (access.credentials.isNotEmpty && !access.credentials.contains(identity.kind))
      Issue(Forbidden(reason: 'credential_${identity.kind.name}')),
  ];

  /// The `from_content` node: reads the body, decodes it, and parses the request with the incoming contract.
  ///
  /// The issues of all parts come back together. The steps are:
  ///
  /// 1. Read the body with the [limit]. A larger body gives `413`. A pause longer than `Timeouts.bodyIdle` gives
  ///    `408`.
  /// 2. If the contract has `BodyRule.none`, do not decode the body. The contract gives `UnknownField` for it.
  /// 3. Decode the body with the codec of its `Content-Type`. A body that does not decode gives `400`.
  /// 4. Parse the path [parameters], the query, the headers, the cookies and the body with the contract.
  /// 5. If the endpoint uses idempotency keys, read the key. Its issues come back with the issues of the contract.
  Future<Checked<_Content>> _fromContent(
    RawRequest request,
    Endpoint<Object?> endpoint,
    Map<String, String> parameters,
    int limit, {
    required String version,
    String? subject,
  }) async {
    final Uint8List bytes;
    switch (await request.body.bytes(limit: limit, idle: security.limits.timeoutsOf(endpoint).bodyIdle)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        bytes = value;
    }
    DecodedBody? body;
    if (bytes.isNotEmpty && endpoint.incoming.body == .none) {
      body = const DecodedBody(null);
    } else if (bytes.isNotEmpty) {
      final contentType = request.header('content-type');
      final Codec codec;
      switch (codecs.forContentType(contentType)) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(:final value):
          codec = value;
      }
      final parameters = MediaType.parse(contentType!)?.parameters ?? const <String, String>{};
      switch (codec.decode(bytes, charset: parameters['charset'], parameters: parameters)) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(:final value):
          final depth = security.limits.depth;
          if (_deeperThan(value, depth)) return Fail(Issues.single(TooDeep(depth), source: .body));
          body = DecodedBody(value, textOnly: codec.textOnly);
      }
    }
    // `Uri.parse` keeps an escape such as `%FF` that is not UTF-8. Thus the decode can fail.
    final Map<String, List<String>> query;
    switch (decodeQuery(request.uri)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        query = value;
    }
    final count = query.values.fold(0, (sum, values) => sum + values.length);
    if (count > security.limits.queryParameters) {
      final bound = Bound(measure: .items, limit: security.limits.queryParameters);
      return Fail(Issues.single(TooLarge(bound), source: .query));
    }
    final headers = <String, List<String>>{};
    for (final MapEntry(:key, :value) in request.headers.entries) {
      (headers[key.toLowerCase()] ??= []).add(value);
    }
    final parts = RequestParts(
      path: parameters,
      // The engine reads `?fields=`, so the incoming contract does not see it.
      query: endpoint.fields.isAllowed ? ({...query}..remove(FieldSelection.parameter)) : query,
      headers: headers,
      cookies: request.cookies,
      body: body,
    );
    final selection = endpoint.fields.isAllowed
        ? endpoint.fields.select(query[FieldSelection.parameter]?.join(','), maxIssues: contracts.maxIssues)
        : const Pass(ChosenFields.whole);
    final parsed = endpoint.incoming.parse(
      parts,
      policy: contracts.withCursors(Cursors(paging, endpoint: endpoint.name, version: version, subject: subject)),
    );
    final key = idempotencyKeyFrom(endpoint.idempotency, parts, acceptBareToken: idempotencyPolicy.acceptBareToken);
    return switch ((parsed, key, selection)) {
      (Fail(issues: final first), Fail(issues: final second), _) => Fail(
        _withSelection(_withNew(first, second), selection),
      ),
      (Fail(:final issues), _, _) || (_, Fail(:final issues), _) => Fail(_withSelection(issues, selection)),
      (_, _, Fail(:final issues)) => Fail(issues),
      (Pass(value: final incoming), Pass(value: final key), Pass()) => Pass((
        incoming: incoming,
        key: key,
        parts: parts,
      )),
    };
  }

  /// Whether [data] has a value deeper than [limit] levels. A value in an object or a list is one level deeper.
  ///
  /// The check does not use recursion, so a very deep value cannot overflow the stack.
  static bool _deeperThan(Object? data, int limit) {
    final pending = [(data, 0)];
    while (pending.isNotEmpty) {
      final (value, level) = pending.removeLast();
      final Iterable<Object?> children = switch (value) {
        Map<Object?, Object?>() => value.values,
        List<Object?>() => value,
        _ => const [],
      };
      for (final child in children) {
        if (level + 1 > limit) return true;
        pending.add((child, level + 1));
      }
    }
    return false;
  }

  /// The `428` issues if [request] does not have the conditional header that [preconditions] needs, or `null`.
  ///
  /// The node checks only that the header is there and is not blank. The PRECONDITION phase compares its value.
  static Issues? _missingPrecondition(RawRequest request, Preconditions preconditions) {
    bool has(String name) => request.header(name)?.trim().isNotEmpty ?? false;
    final at = IssuePath.header / 'if-match';
    // The engine ignores an `If-Unmodified-Since` that is not an HTTP date (RFC 9110). Thus such a header does not
    // meet the requirement.
    final since = request.header('if-unmodified-since');
    final hasDate = since != null && parseHttpDate(since) != null;
    return switch (preconditions) {
      .ifMatchRequired when !has('if-match') => Issues.single(
        const PreconditionRequired('If-Match'),
        at: at,
      ),
      .ifMatchOrUnmodifiedSinceRequired when !has('if-match') && !hasDate => Issues.single(
        const PreconditionRequired('If-Match'),
        at: at,
        hint: Because(
          has('if-unmodified-since')
              ? 'Send If-Match, or If-Unmodified-Since with an HTTP date, for example Sun, 06 Nov 1994 08:49:37 GMT.'
              : 'Send If-Match or If-Unmodified-Since.',
        ),
      ),
      .none || .ifMatchRequired || .ifMatchOrUnmodifiedSinceRequired => null,
    };
  }

  /// The `415` issues for the media type [contentType], or `null` if the endpoint accepts it.
  ///
  /// If the endpoint has [consumes], the media type must be one of them. A codec must also decode the media type.
  Issues? _unsupported(String? contentType, Set<String>? consumes) {
    if (consumes != null) {
      final essence = contentType == null ? null : MediaType.parse(contentType)?.essence;
      final accepted = {for (final type in consumes) MediaType.parse(type)?.essence ?? type.toLowerCase()};
      if (!accepted.contains(essence)) {
        return Issues.single(UnsupportedMediaType(contentType, [...accepted]..sort()));
      }
    }
    return codecs.forContentType(contentType).issuesOrNull;
  }

  Handled _reject(
    RawRequest request,
    TraceRecorder trace,
    Node node,
    Issues issues, {
    required AcceptHeader accept,
    int? status,
    List<String> challenges = const [],
  }) {
    final (language, messages) = _languageOf(request);
    var response = _encoder
        .encode(
          Reply.reject(issues, status: status),
          accept: accept,
          requestId: request.meta.requestId,
          messages: messages,
        )
        .response;
    if (languages.isNotEmpty) {
      response = RawResponse(
        status: response.status,
        headers: response.headers.set('content-language', language),
        body: response.body,
      );
    }
    // RFC 9110, section 11.6.1: a 401 response has a challenge for each scheme that the server accepts.
    if (response.status == 401 && challenges.isNotEmpty) {
      response = RawResponse(
        status: response.status,
        headers: challenges.fold(response.headers, (headers, value) => headers.add('www-authenticate', value)),
        body: response.body,
      );
    }
    return Handled(response, trace.finish(status: response.status, terminalNode: node));
  }

  @override
  String toString() => 'App(${_table.routes.length} routes)';
}

/// The response to a request, and the trace of the request.
final class Handled {
  /// Makes the result of [App.handle].
  const Handled(
    this.response,
    this.trace, {
    this.afterResponse,
    this.effects = const [],
    this.streamed = false,
    this.writeTimeout,
  });

  /// The response.
  final RawResponse response;

  /// The path of the request through the decision diagram.
  final DecisionTrace trace;

  /// The work to do after the response, or `null` if there is no work. For example, the `afterCommit` effects.
  ///
  /// Send the response to the client first. Then call this function one time. It does not throw. If you do not
  /// call it, the work does not occur.
  final Future<void> Function()? afterResponse;

  /// The effects that the handler recorded, with their state, in the sequence of the records.
  ///
  /// The work in [afterResponse] changes the state of an eager effect and of an `afterCommit` effect.
  final List<SettledEffect> effects;

  /// Whether the body is the stream of a `StreamedPayload`, which the engine did not read yet.
  ///
  /// The engine keeps the work of the request open until the stream ends.
  final bool streamed;

  /// The longest time that one write of the body can wait for the client, or `null` for no limit.
  ///
  /// The value is `Timeouts.write` of the endpoint, or of the app if no route matched. An adapter of `dart:io`
  /// closes the connection if the client does not read for this time.
  final Duration? writeTimeout;

  /// This result with the header [name] added to the response. If [replace] is `true`, the value replaces each
  /// value of the header.
  Handled withHeader(String name, String value, {bool replace = false}) => .new(
    RawResponse(
      status: response.status,
      headers: replace ? response.headers.set(name, value) : response.headers.add(name, value),
      body: response.body,
    ),
    trace,
    afterResponse: afterResponse,
    effects: effects,
    streamed: streamed,
    writeTimeout: writeTimeout,
  );

  /// This result with the [effects].
  Handled withEffects(List<SettledEffect> effects) => .new(
    response,
    trace,
    afterResponse: afterResponse,
    effects: effects,
    streamed: streamed,
    writeTimeout: writeTimeout,
  );

  /// This result with the write timeout [limit].
  Handled withWriteTimeout(Duration? limit) => .new(
    response,
    trace,
    afterResponse: afterResponse,
    effects: effects,
    streamed: streamed,
    writeTimeout: limit,
  );
}

/// The state of a recorded effect, in `Handled.effects`.
enum EffectStatus {
  /// The request did not commit, so the effect does not go out.
  discarded,

  /// The effect is in the outbox. The relay delivers it.
  stored,

  /// The effect waits for the work after the response.
  pending,

  /// The work after the response delivered the effect.
  delivered,

  /// The work after the response did not deliver the effect. An eager effect stays in the outbox for the relay. An
  /// `afterCommit` effect is dropped.
  failed,
}

/// A recorded effect, with its delivery and its state.
final class SettledEffect {
  SettledEffect._(this.record, this.delivery, {required this.eager, required EffectStatus status}) : _status = status;

  /// The record of the effect.
  final RecordedEffect record;

  /// The effect: the value that the handler recorded.
  Object get effect => record.effect;

  /// The delivery of the route of the effect, or `null` if no route accepts the effect.
  final EffectDelivery? delivery;

  /// Whether the effect is an eager outbox effect.
  final bool eager;

  /// The state of the effect. The work after the response can change it.
  EffectStatus get status => _status;
  EffectStatus _status;

  @override
  String toString() => 'SettledEffect(${effect.runtimeType}, ${delivery?.name ?? 'no delivery'}, ${_status.name})';
}

/// The result of the `from_content` node: the parsed request, its idempotency key, and the parts that the node
/// read.
typedef _Content = ({Object? incoming, String? key, RequestParts parts});

/// A key that the `check_idempotency` node claimed for a request.
///
/// The settle step completes the key with the [response] if the work commits. If the work commits with no
/// [response], or rolls back, the engine releases the key.
final class _KeyClaim {
  _KeyClaim(this.store, this.key, this.retention);

  final IdempotencyStore store;
  final IdempotencyScopedKey key;
  final Duration retention;

  /// The `2xx` response to keep, or `null`.
  StoredResponse? response;

  /// Completes the key with the [response], or releases the key if there is no [response].
  Future<Checked<void>> settle() => switch (response) {
    final response? => store.complete(key, response, retention: retention),
    null => store.release(key),
  };
}

/// The rate-limit headers of one request: the states of the policies, and the wait of a refused request.
///
/// The headers follow the IETF draft of the `RateLimit` header fields:
///
/// - `RateLimit-Policy` lists each policy that the engine checked, with its quota `q` and its window `w` in seconds.
/// - `RateLimit` gives the policy with the fewest requests left, with the remaining count `r` and the seconds `t`
///   until it resets. For a refused request, it gives the policy that refused it, with `r=0`.
/// - `Retry-After` is on a `429` and on the `503` of a store that failed with `RateLimitFailure.deny`.
final class _RateHeaders {
  final List<PolicyState> states = [];
  (String, Duration)? refused;
  Duration? retryAfter;

  Handled apply(Handled handled) {
    var result = handled;
    if (states.isNotEmpty) {
      final policies = [
        for (final state in states) '${_name(state.policy)};q=${state.limit};w=${wholeSeconds(state.window)}',
      ];
      final (policy, remaining, reset) = switch (refused) {
        (final policy, final wait) => (policy, 0, wait),
        null => switch (states.reduce(_tighter)) {
          final state => (state.policy, state.remaining, state.resetIn),
        },
      };
      result = result
          .withHeader('ratelimit-policy', policies.join(', '))
          .withHeader('ratelimit', '${_name(policy)};r=$remaining;t=${wholeSeconds(reset)}');
    }
    if (retryAfter case final wait? when result.response.status == 429 || result.response.status == 503) {
      // The problem of an `Unavailable` can have `Retry-After` already. A second header gives `30, 30` in an
      // adapter, and that is not a delay. Thus replace the header.
      result = result.withHeader('retry-after', '${wholeSeconds(wait)}', replace: true);
    }
    return result;
  }

  /// The state with fewer requests left. If both have the same count, the state with the longer wait.
  static PolicyState _tighter(PolicyState a, PolicyState b) =>
      b.remaining < a.remaining || (b.remaining == a.remaining && b.resetIn > a.resetIn) ? b : a;

  /// The [name] as a Structured Field string.
  static String _name(String name) => '"${name.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';
}

/// Whether the success body of [endpoint] does not use a codec: a `Rendered` or a `RawPayload`.
///
/// This is true if no success response has a contract, and the endpoint has a success status with no contract that
/// is not `204`. A `204` has no body, so it does not count.
bool _repliesWithoutCodec(Endpoint<Object?> endpoint) {
  final success = [
    for (final MapEntry(key: status, :value) in endpoint.responses.entries)
      if (status >= 200 && status < 300) (status, value),
  ];
  final contracted = success.any((entry) => entry.$2.contract != null || entry.$2.versions.isNotEmpty);
  return !contracted && success.any((entry) => entry.$1 != 204);
}

/// Whether the [endpoint] has a stream response, and [accept] agrees with a form of the stream.
///
/// The forms are the sequence of each `SequenceCodec` of [codecs], for example NDJSON, CSV and Server-Sent Events.
/// The encoder of the response chooses the form.
bool _acceptsStream(Endpoint<Object?> endpoint, CodecRegistry codecs, AcceptHeader accept) =>
    endpoint.responses.values.any((spec) => spec.streams) &&
    [
      for (final codec in codecs.codecs)
        if (codec case final SequenceCodec sequence when codec.canEncode) sequence.sequenceType,
      CsvWriter.type,
      SseWriter.type,
    ].any((type) => accept.qualityOf(type).$1 > 0);

/// The work of a streamed body. The work stays open until the client reads the stream to its end.
final class _Held<D> {
  _Held(this.work, this.request);

  final Work<D> work;
  final RawRequest request;

  /// The stream that settles the work when it ends.
  Stream<List<int>>? stream;

  /// `true` after a listener starts to read the [stream].
  bool started = false;

  /// `true` after the work commits or rolls back.
  bool settled = false;
}

/// Adds the issues of the incoming contract of [endpoint] to [startup]: the path parameters and the text patterns.
void _checkIncoming(Endpoint<Object?> endpoint, StartupIssues startup) {
  _checkPathParameters(endpoint, startup);
  checkTextPatterns(endpoint, startup);
}

/// Compares the parameters of the path template of [endpoint] with the path values that its incoming contract reads.
///
/// - A path value that the contract reads and the template does not have is an error. Each request then gets `422`.
/// - A parameter of the template that the contract does not read is a warning, if the contract reads other path
///   values. A contract that reads no path value gives no warning: the handler ignores the path on purpose.
///
/// A template that does not parse has its issue from `RouteTable.build`, so this function does nothing for it.
void _checkPathParameters(Endpoint<Object?> endpoint, StartupIssues startup) {
  if (PathTemplate.parse(endpoint.path) case Pass(value: final template)) {
    final declared = template.parameters;
    final read = endpoint.incoming.describe().children['path']?.children.keys.toList() ?? const <String>[];
    final names = declared.isEmpty ? 'no parameters' : 'the parameters ${declared.join(', ')}';
    for (final name in read.where((name) => !declared.contains(name))) {
      startup.route(
        endpoint.name,
        Inconsistent(['path', name], 'path_parameter_not_in_template'),
        'the contract ${endpoint.incoming.name} reads the path value $name, but the template ${endpoint.path} has '
        '$names. Each request gets 422. Use the same name in the template and in the contract.',
      );
    }
    for (final name in read.isEmpty ? const <String>[] : declared.where((name) => !read.contains(name))) {
      startup.route(
        endpoint.name,
        Inconsistent(['path', name], 'path_parameter_not_read'),
        'the template ${endpoint.path} has the parameter $name, but the contract ${endpoint.incoming.name} does not '
        'read it.',
        severity: .warning,
      );
    }
  }
}
