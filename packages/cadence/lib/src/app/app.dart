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
import '../http/status_class.dart';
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
import '../support/retry_policy.dart';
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
import 'cross_site.dart';
import 'method_policy.dart';
import 'pattern_checks.dart';
import 'route_listing.dart';
import 'security_policy.dart';
import 'startup_issues.dart';
import 'system_policy.dart';

part 'startup_checks.dart';
part 'system_phase.dart';
part 'cors_headers.dart';
part 'preconditions.dart';
part 'app_rate_limits.dart';
part 'process_phase.dart';
part 'settle.dart';
part 'handled.dart';
part 'process_steps.dart';
part 'process_content.dart';
part 'process_reply.dart';
part 'system_records.dart';
part 'system_post.dart';
part 'system_access.dart';
part 'request_process.dart';
part 'request_gate.dart';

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
  App._(this._parts, this._table) : _logger = _parts.observability.logger();

  /// The settings of the app, except the routes.
  final _AppParts<R, D> _parts;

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
    final b = _Build<R, D>(
      routes: routes,
      root: root,
      work: work,
      workDefaults: workDefaults,
      unbound: unbound,
      effects: effects,
      jobs: jobs,
      authenticator: authenticator,
      codecs: codecs,
      versions: versions,
      methods: methods,
      paging: paging,
      rateLimits: rateLimits,
      idempotency: idempotency,
      security: security,
      namespace: namespace,
    );
    final startup = StartupIssues()..addAll(b.issues());
    return startup.finish(
      () => App._(
        _AppParts(
          root: root,
          work: work,
          workDefaults: workDefaults,
          commitWhen: commitWhen ?? Commit.statusBelow(400),
          unboundDeps: b.deps,
          effectRegistry: b.allEffects,
          jobRegistry: b.jobRegistry,
          jobStore: b.jobStore,
          effectDeps: b.effectDeps,
          authenticator: b.appAuthenticator,
          codecs: b.registry,
          system: system,
          versions: versions,
          idempotencyPolicy: idempotency.policy,
          idempotency: b.idempotencyStore,
          outbox: b.outbox,
          security: security,
          contracts: b.contractsWith(outgoing),
          warnings: startup.warnings,
          encoder: b.encoderWith(system, outgoing: outgoing, languages: languages),
          observability: observability.withNamespace(namespace),
          interceptors: List.unmodifiable(interceptors),
          messages: languages.messages,
          languages: Map.unmodifiable(languages.others),
          defaultLanguage: languages.defaultLanguage,
          paging: paging,
          rateLimits: rateLimits,
          rateStore: rateLimits.store ?? InMemoryRateLimitStore(),
          clock: clock,
          namespace: namespace,
          flags: flags,
          operationsBuilder: operations,
          maxEffects: effects.maxEffects,
        ),
        b.table.valueOrNull!,
      ),
    );
  }

  /// The messages and the titles of the problems in the [defaultLanguage].
  IssueMessages get messages => _parts.messages;

  /// The messages of each other language, by its language tag.
  Map<String, IssueMessages> get languages => _parts.languages;

  /// The language tag of [messages].
  String get defaultLanguage => _parts.defaultLanguage;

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
  R get root => _parts.root;

  /// The unit of work of each request with a route, or `null` if the app has no unit of work.
  UnitOfWork<R, D>? get work => _parts.work;

  /// Decides if the work of a request commits. `Route.commitWhen` replaces it for one route.
  CommitWhen get commitWhen => _parts.commitWhen;

  /// The options of the work of each request. `Route.work` replaces each option for one route.
  WorkOptions get workDefaults => _parts.workDefaults;

  /// Whether [route] runs with no work, although the app has a unit of work.
  bool _noWork(Route<Object?, D> route) =>
      work != null && work is! NoUnitOfWork && _scopeOf(route, workDefaults) == .none;

  /// The authenticator of the app. A route can replace it with `Route.authenticator`.
  Authenticator<D> get authenticator => _parts.authenticator;

  /// The codecs of the app.
  CodecRegistry get codecs => _parts.codecs;

  /// The settings of the SYSTEM phase.
  SystemPolicy get system => _parts.system;

  /// The settings of the idempotency keys.
  IdempotencyPolicy get idempotencyPolicy => _parts.idempotencyPolicy;

  /// Gives the idempotency store from the dependencies of a request, or `null` if the app has no store.
  IdempotencyStore Function(D deps)? get _idempotency => _parts.idempotency;

  /// Gives the outbox store from the dependencies of a request, or `null` if the app has no store.
  OutboxStore Function(D deps)? get _outbox => _parts.outbox;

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
  VersionPolicy get versions => _parts.versions;

  /// The security settings.
  SecurityPolicy get security => _parts.security;

  /// The limits and the rules of the contracts that parse each request. `App.build` makes it from
  /// `SecurityPolicy.limits` and the outgoing policy.
  ContractPolicy get contracts => _parts.contracts;

  /// The keys and the expiry of the cursors. `App.build(paging:)` gives it.
  PagingPolicy get paging => _parts.paging;

  /// The rate limits of the app. `App.build(rateLimits:)` gives them.
  RateLimits get rateLimits => _parts.rateLimits;

  /// The store of the rate limits.
  RateLimitStore get _rateStore => _parts.rateStore;

  /// The clock that gives the time of each recorded effect. `App.build(clock:)` gives it.
  Clock get clock => _parts.clock;

  /// The source of the feature flags, or `null`. `App.build(flags:)` gives it.
  FlagSource? get flags => _parts.flags;

  /// Gives the store of the long-running operations, or `null`. `App.build(operations:)` gives it.
  OperationStore Function(D deps)? get operationsBuilder => _parts.operationsBuilder;

  /// The namespace of the codes of the framework in a problem. `App.build(namespace:)` gives it.
  String get namespace => _parts.namespace;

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
  List<Issue> get warnings => _parts.warnings;

  /// The logs of the app.
  Observability get observability => _parts.observability;

  /// The interceptors, in sequence. The first interceptor is the outer one: it runs first and gives the response.
  List<Interceptor<R>> get interceptors => _parts.interceptors;

  final Logger _logger;

  /// The delivery of each type of effect. It has the registry of the `EffectHandling` of `App.build`. If the app
  /// has jobs, it also has the route that adds a job.
  EffectRegistry<D> get effectRegistry => _parts.effectRegistry;

  /// The maximum number of effects of one request or one job attempt: `EffectHandling.maxEffects`.
  ///
  /// A request with more effects gets `500`, and its work rolls back. `JobRunner.of` uses the same limit.
  int get maxEffects => _parts.maxEffects;

  /// Settles the effects of each request. The `JobRunner` uses a settler with the same registry and limit.
  late final EffectSettler<D> _settler = .new(effectRegistry, maxEffects: maxEffects);

  /// The background jobs and the options of their queues: the registry of the `Jobs` of `App.build`.
  JobRegistry<D> get jobRegistry => _parts.jobRegistry;

  /// Whether the app has a background job. The relay job of the outbox counts.
  bool get hasJobs => jobRegistry.jobs.isNotEmpty;

  JobStore Function(D deps)? get _jobStore => _parts.jobStore;

  /// Gives the job store from the dependencies of a work, or `null` if the app has no job store.
  JobStore Function(D deps)? get jobStore => _jobStore;

  D Function(R root)? get _unbound => _parts.unboundDeps;
  D Function(R root)? get _effectDeps => _parts.effectDeps;
  final RouteTable<D> _table;
  ReplyEncoder get _encoder => _parts.encoder;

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
    return RouteTable.build(chosen).map(_withTable);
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
    return RouteTable.build(changed).map(_withTable);
  }

  /// Gives an app that has the settings of this app, and the routes of [table].
  App<R, D> _withTable(RouteTable<D> table) => ._(_parts, table);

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

  Future<Handled> _handle(RawRequest received, {required bool explain}) async {
    final (request, trace) = _opened(received, explain: explain);
    final handled = await _guarded(request, trace);
    return _afterAnswer(request, trace, handled);
  }

  /// Gives the request with its id and trace id, and the recorder of its trace.
  (RawRequest, TraceRecorder) _opened(RawRequest received, {required bool explain}) {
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
    return (request, trace);
  }

  /// Answers the request in a guarded zone. An error gives the response of the safety net.
  ///
  /// An error after the response goes only to the log.
  Future<Handled> _guarded(RawRequest request, TraceRecorder trace) {
    final done = Completer<Handled>();
    runZonedGuarded(
      () async {
        final Handled handled;
        try {
          handled = await _answer(request, trace);
        } on Object catch (error, stackTrace) {
          return _complete(done, () => _safetyNet(request, trace, error, stackTrace: stackTrace));
        }
        _complete(done, () => _withSafeHeaders(request, trace, handled));
      },
      (error, stackTrace) {
        if (done.isCompleted) return _logThrown(request, error, stackTrace, afterResponse: true);
        done.complete(_safetyNet(request, trace, error, stackTrace: stackTrace));
      },
    );
    return done.future;
  }

  /// Gives the [handled] response, or a `500` from the safety net if a header of the response is not safe.
  ///
  /// A header with CR, LF or NUL can split the response. A server also refuses a name that is not a token, and a
  /// value with a character that is not visible ASCII.
  Handled _withSafeHeaders(RawRequest request, TraceRecorder trace, Handled handled) {
    final name = _unsafeHeader(handled.response.headers);
    if (name == null) return handled;
    final error = StateError('the response header $name is not a token, or its value is not visible ASCII');
    return _safetyNet(request, trace, error, stackTrace: .current);
  }

  /// Runs the steps after the answer. These steps are:
  ///
  /// - the post steps.
  /// - the release of the held work and the slots.
  /// - the log, the metrics and the trace.
  /// - the write timeout.
  Future<Handled> _afterAnswer(RawRequest request, TraceRecorder trace, Handled handled) async {
    final posted = _posted(request, handled);
    await _dropHeld(trace, posted.response);
    final result = _freeSlots(request, trace, posted);
    _logSummary(request, result);
    final kept = _keepTrace(request, _measure(request, result));
    return kept.withWriteTimeout(_writeTimeouts[kept.trace.endpoint] ?? _writeTimeout);
  }

  /// Gives the [handled] response after the post steps. If a post step throws, gives the response without the post
  /// steps, because `handle` does not throw.
  Handled _posted(RawRequest request, Handled handled) {
    try {
      return _undeclared(request, _post(request, handled));
    } on Object {
      return handled;
    }
  }

  /// Writes the summary of the request to the log, if the policy of the logs asks for it.
  void _logSummary(RawRequest request, Handled result) {
    final logs = observability.logs;
    if (!logs.summary) return;
    RequestSummary.of(result.trace).writeTo(_requestLogger(request), logBadRequests: logs.logBadRequests);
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

  /// The descriptions of the incoming contracts that have a deprecated field, by the name of the endpoint. The value
  /// is `null` if the contract has no deprecated field.
  final _deprecatable = <String, SchemaDescription?>{};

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

  /// The cache policy of each endpoint that has one, by the name of the endpoint.
  late final Map<String, CachePolicy> _caches = {
    for (final route in _table.routes)
      if (route.endpoint.cache != .none) route.endpoint.name: route.endpoint.cache,
  };

  @override
  String toString() => 'App(${_table.routes.length} routes)';
}

/// Completes [done] with the response of [make], if [done] is not complete.
void _complete(Completer<Handled> done, Handled Function() make) {
  if (!done.isCompleted) done.complete(make());
}

/// The settings of an [App], except its routes. `App.build` makes them one time. A copy of the app with other
/// routes keeps the same settings.
final class _AppParts<R, D> {
  _AppParts({
    required this.root,
    required this.work,
    required this.workDefaults,
    required this.commitWhen,
    required this.unboundDeps,
    required this.effectRegistry,
    required this.jobRegistry,
    required this.jobStore,
    required this.effectDeps,
    required this.authenticator,
    required this.codecs,
    required this.system,
    required this.versions,
    required this.idempotencyPolicy,
    required this.idempotency,
    required this.outbox,
    required this.security,
    required this.contracts,
    required this.warnings,
    required this.encoder,
    required this.observability,
    required this.interceptors,
    required this.messages,
    required this.languages,
    required this.defaultLanguage,
    required this.paging,
    required this.rateLimits,
    required this.rateStore,
    required this.clock,
    required this.namespace,
    required this.flags,
    required this.operationsBuilder,
    required this.maxEffects,
  });

  final R root;
  final UnitOfWork<R, D>? work;
  final WorkOptions workDefaults;
  final CommitWhen commitWhen;
  final D Function(R root)? unboundDeps;
  final EffectRegistry<D> effectRegistry;
  final JobRegistry<D> jobRegistry;
  final JobStore Function(D deps)? jobStore;
  final D Function(R root)? effectDeps;
  final Authenticator<D> authenticator;
  final CodecRegistry codecs;
  final SystemPolicy system;
  final VersionPolicy versions;
  final IdempotencyPolicy idempotencyPolicy;
  final IdempotencyStore Function(D deps)? idempotency;
  final OutboxStore Function(D deps)? outbox;
  final SecurityPolicy security;
  final ContractPolicy contracts;
  final List<Issue> warnings;
  final ReplyEncoder encoder;
  final Observability observability;
  final List<Interceptor<R>> interceptors;
  final IssueMessages messages;
  final Map<String, IssueMessages> languages;
  final String defaultLanguage;
  final PagingPolicy paging;
  final RateLimits rateLimits;
  final RateLimitStore rateStore;
  final Clock clock;
  final String namespace;
  final FlagSource? flags;
  final OperationStore Function(D deps)? operationsBuilder;
  final int maxEffects;
}
