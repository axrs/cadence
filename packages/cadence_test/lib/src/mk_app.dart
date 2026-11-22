/// The whole engine of an app in memory, with no transport.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart' show fail;

import 'fake_idempotency_store.dart';
import 'fake_job_store.dart';
import 'fake_outbox_store.dart';
import 'fake_unit_of_work.dart';
import 'issue_coverage.dart';
import 'mk_clock.dart';
import 'mk_jobs.dart';
import 'mk_logger.dart';
import 'mk_rate_limits.dart';
import 'mk_request.dart';
import 'mk_response.dart';
import 'strict_check.dart';

/// When `MkApp.send` runs the after-response work of a request, for example the `afterCommit` effects.
enum AfterResponseMode {
  /// `send` runs the work before it returns. A test can check the work at once. This is the default.
  beforeSendReturns,

  /// `send` returns the response first, and keeps the work. The work runs when the test calls `MkApp.settle`.
  ///
  /// Use this mode to test the state between the response and the work, as a client sees it.
  deferred,
}

/// An app for a test. It makes the app with `App.build`, and sends each [MkRequest] through the full engine.
///
/// ```dart
/// final app = MkApp(routes: [GetProductHandler.route], dependencies: ShopDeps.fake(products: store));
/// final res = await app.send(MkRequest.get('/products/prd_1'));
/// expect(res, hasStatus(200));
/// ```
///
/// The root dependencies and the request dependencies are the same [dependencies] of the type [D]. A unit of work
/// can bind a different `D` for each request.
///
/// Strict mode is on by default. Then a request fails the test in these cases:
///
/// - The app gives an internal issue, for example from the safety net or from an outgoing contract. Strict mode
///   sets the `OutgoingPolicy` to `fail`.
/// - The status or an issue of the response is not in the documents of the endpoint (`documentedIssues` and
///   `responses`). The message gives the line to add.
///
/// Strict mode also records the domain issues of each response in [coverage].
///
/// Warning: Use `MkApp` only in a test. If `App.build` fails, or if a request does not encode, `MkApp` fails the
/// test.
final class MkApp<D> {
  /// Makes the app with `App.build`.
  ///
  /// If the build fails, the test fails, and the message lists all startup issues. Each parameter has the same
  /// meaning as in `App.build`. [MkRequest.version] with no source uses the first source of [versions].
  /// The default [observability] keeps the log lines in [logs] at each level, and does not print them.
  /// If [strict] is `false`, `MkApp` does not do the checks of strict mode, and keeps the [outgoing] policy.
  ///
  /// In strict mode, [coverage] records the domain issues of each response. The default is `IssueCoverage.shared`,
  /// which writes the records for `cadence check --issues`. Strict mode off records nothing.
  ///
  /// The groups [idempotency], [effects] and [jobs] have the same types as in `App.build`. If a group gives no
  /// store, `MkApp` gives a fake store:
  ///
  /// - If a route uses idempotency keys, the default store of [idempotency] is a new `FakeIdempotencyStore`, and the
  ///   default [work] is a new `FakeUnitOfWork`. Read the store with [MkApp.idempotency].
  /// - If [effects] has an outbox route, the default outbox store is a new `FakeOutboxStore`, and the default [work]
  ///   is a new `FakeUnitOfWork`. Read the store with [MkApp.outbox].
  ///
  /// The default [paging] has one fixed key for tests, so a route with paging builds.
  ///
  /// If [jobs] has a job, the app gets a new `FakeJobStore`, a new `FakeOutboxStore` and a new `FakeUnitOfWork`,
  /// if you do not give them. A store of [jobs] must be a `FakeJobStore`, so that [MkApp.jobs] can run the jobs. The jobs use the [clock]. The default clock starts at 2026-01-01T00:00:00Z. Run the
  /// jobs with [MkApp.jobs].
  ///
  /// The handlers start long-running operations in [operations], for example an `InMemoryOperationStore`.
  ///
  /// The handlers read the feature flags of [flags], for example an `MkFlags`. With no source, each flag has its
  /// fallback.
  ///
  /// The app gives each recorded effect the time of the [clock]. The default outbox store also uses the [clock].
  ///
  /// The [languages] go to `App.build`: the messages of the problems in each language, as `Languages` gives them.
  ///
  /// The [namespace] goes to `App.build`. It takes the place of `cadence` in the codes of the framework in a
  /// problem. Thus a test of an app with the namespace `shop` expects `shop.not_found`.
  factory MkApp({
    required List<Route<Object?, D>> routes,
    required D dependencies,
    VersionPolicy versions = const VersionPolicy.single(),
    Authenticator<D>? authenticator,
    UnitOfWork<D, D>? work,
    WorkOptions workDefaults = const WorkOptions(),
    CommitWhen? commitWhen,
    IdempotencyKeys<D> idempotency = const IdempotencyKeys(),
    EffectHandling<D> effects = const EffectHandling(),
    Jobs<D> jobs = const Jobs(),
    MkClock? clock,
    CodecRegistry? codecs,
    SystemPolicy system = const SystemPolicy(),
    PagingPolicy paging = MkApp.testPaging,
    SecurityPolicy security = const SecurityPolicy.strict(),
    OutgoingPolicy outgoing = .fail,
    Languages languages = const Languages(),
    Observability? observability,
    List<Interceptor<D>> interceptors = const [],
    MkRateLimits? rateLimits,
    AfterResponseMode afterResponse = .beforeSendReturns,
    bool strict = true,
    IssueCoverage? coverage,
    String namespace = Problem.defaultNamespace,
    FlagSource? flags,
    OperationStore? operations,
  }) => _make(
    routes: routes,
    dependencies: dependencies,
    versions: versions,
    authenticator: authenticator,
    work: work,
    workDefaults: workDefaults,
    commitWhen: commitWhen,
    idempotency: idempotency,
    effects: effects,
    jobs: jobs,
    clock: clock,
    codecs: codecs,
    system: system,
    paging: paging,
    security: security,
    outgoing: outgoing,
    languages: languages,
    observability: observability,
    interceptors: interceptors,
    rateLimits: rateLimits,
    afterResponse: afterResponse,
    strict: strict,
    coverage: coverage,
    namespace: namespace,
    flags: flags,
    operations: operations == null ? null : (_) => operations,
  );

  MkApp._(
    this.app,
    this.logs,
    this.idempotency,
    this.outbox,
    this.jobs,
    this.rateLimits, {
    required this.strict,
    required this.afterResponse,
    required this.coverage,
  });

  /// Makes the app with `App.build`. [MkApp.new] and [MkApp.of] use this method.
  ///
  /// The [operations] function and the [unbound] function have the same meaning as in `App.build`.
  static MkApp<T> _make<T>({
    required List<Route<Object?, T>> routes,
    required T dependencies,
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
    required OperationStore Function(T dependencies)? operations,
    T Function(T root)? unbound,
  }) {
    final logs = MkLogger();
    final usesKeys = routes.any((route) => route.endpoint.idempotency.usesKeys);
    final store = idempotency.store?.call(dependencies) ?? (usesKeys ? FakeIdempotencyStore() : null);
    final hasJobs = jobs.registry.jobs.isNotEmpty;
    final usesOutbox = hasJobs || effects.registry.routes.any((route) => route.delivery == .outbox);
    final time = clock ?? MkClock(DateTime.utc(2026));
    final outboxStore = effects.outbox?.call(dependencies) ?? (usesOutbox ? FakeOutboxStore(clock: time) : null);
    final limits = rateLimits ?? MkRateLimits();
    final FakeJobStore jobStore;
    switch (jobs.store?.call(dependencies)) {
      case null:
        jobStore = FakeJobStore(now: time.now);
      case final FakeJobStore given:
        jobStore = given;
      case final other:
        fail(
          'MkApp needs a FakeJobStore in jobs.store, so that MkApp.jobs can run the jobs. It got ${other.runtimeType}.',
        );
    }
    final built = App.build<T, T>(
      routes: routes,
      root: dependencies,
      versions: versions,
      work: work ?? (usesKeys || usesOutbox ? FakeUnitOfWork<T>() : null),
      workDefaults: workDefaults,
      commitWhen: commitWhen,
      unbound: unbound,
      idempotency: IdempotencyKeys(store: store == null ? null : (_) => store, policy: idempotency.policy),
      effects: EffectHandling(
        registry: effects.registry,
        outbox: outboxStore == null ? null : (_) => outboxStore,
        relay: effects.relay,
        maxEffects: effects.maxEffects,
      ),
      jobs: Jobs(registry: jobs.registry, store: hasJobs ? (_) => jobStore : null),
      authenticator: authenticator,
      codecs: codecs,
      system: system,
      paging: paging,
      security: security,
      outgoing: strict ? .fail : outgoing,
      languages: languages,
      observability: observability ?? Observability(logs: LogPolicy(outputs: [logs.output])),
      interceptors: interceptors,
      rateLimits: limits.withClock(time),
      clock: time,
      namespace: namespace,
      flags: flags,
      operations: operations,
    );
    return switch (built) {
      Pass(:final value) => MkApp._(
        value,
        logs.records,
        store,
        outboxStore,
        MkJobs(value, store: jobStore, clock: time),
        limits,
        strict: strict,
        afterResponse: afterResponse,
        coverage: strict ? (coverage ?? .shared) : null,
      ),
      Fail(:final issues) => fail('App.build failed with ${issues.length} issue(s):\n${_list(issues)}'),
    };
  }

  /// Makes a test app from the [app] that your service builds, for example
  /// `MkApp.of(expectPass(buildMyNotesApp(toolingRoot())))`.
  ///
  /// The test app has these settings of the [app]:
  ///
  /// - the routes, the versions, the authenticator, the codecs and the system policy
  /// - the unit of work, its options (`workDefaults`) and `commitWhen`
  /// - the policy of the idempotency keys
  /// - the effect routes, the options of the outbox relay, the jobs and the options of their queues
  /// - the paging, the security, the outgoing policy, the languages and the namespace
  /// - the interceptors, the rules of the rate limits, the feature flags and the operation store
  ///
  /// `MkApp.of` replaces these settings with the parts of a test, the same as [MkApp.new]:
  ///
  /// - The observability: [logs] keeps the log lines. The metrics, the spans and the traces of the [app] do not go
  ///   out.
  /// - The clock: an [MkClock], or the [clock] that you give.
  /// - The store of the rate limits: an [MkRateLimits], or the [rateLimits] that you give.
  /// - The idempotency store, the outbox store and the job store: the store that you give. Else a fake store for
  ///   each store that the routes need.
  /// - In strict mode, the outgoing policy is `fail`.
  ///
  /// `MethodPolicy` is a check of `App.build` only. The [app] passed the check, so the test app does not need it.
  ///
  /// Give [work] to replace the unit of work of the [app]. For example, give a `FakeUnitOfWork` in place of a work on
  /// a database. Give [operations] to replace the operation store. The other parameters have the same meaning as in
  /// [MkApp.new].
  ///
  /// The root of the test app is its dependencies [dependencies]. If the root of the [app] is not a [T], give
  /// [unbound]. This function makes the dependencies from the root of the [app]. The default is the `unbound`
  /// function of the [app]. `MkApp.of` calls it one time. Then:
  ///
  /// - A route with no work, an effect handler and a job handler get the [dependencies].
  /// - The unit of work and the interceptors of the [app] get the root of the [app].
  /// - If an interceptor gives a different root with `withRoot`, the work of the request begins with that root. A route
  ///   with no work does not get that root.
  ///
  /// If the root of the [app] is not a [T], and there is no [unbound] function, the test fails.
  static MkApp<T> of<R, T>(
    App<R, T> app, {
    T Function(R root)? unbound,
    UnitOfWork<T, T>? work,
    IdempotencyStore? idempotency,
    OutboxStore? outbox,
    FakeJobStore? jobStore,
    MkClock? clock,
    Observability? observability,
    MkRateLimits? rateLimits,
    AfterResponseMode afterResponse = .beforeSendReturns,
    bool strict = true,
    IssueCoverage? coverage,
    OperationStore? operations,
  }) {
    final T dependencies;
    final UnitOfWork<T, T>? appWork;
    final List<Interceptor<T>> interceptors;
    T Function(T root)? appUnbound;
    if (unbound == null && app is App<T, T>) {
      final same = app as App<T, T>;
      dependencies = same.root;
      appWork = same.work;
      interceptors = same.interceptors;
      appUnbound = same.unbound;
    } else {
      final make =
          unbound ??
          app.unbound ??
          fail(
            'MkApp.of: the root of the app is a ${app.root.runtimeType}, not a $T. Give MkApp.of an unbound '
            'function that makes a $T from the root.',
          );
      dependencies = make(app.root);
      final roots = _Roots<R>(app.root);
      appWork = switch (app.work) {
        null => null,
        NoUnitOfWork(:final reason) => UnitOfWork.none(reason: reason),
        final given => _RootWork<R, T>(given, roots),
      };
      interceptors = [for (final interceptor in app.interceptors) _RootInterceptor<R, T>(interceptor, roots)];
    }
    final registry = app.jobRegistry;
    final hasJobs = registry.jobs.isNotEmpty;
    // `App.build` added the relay job and the route of `EnqueueJob` with the stores of the app. Remove them. The
    // build of the test app adds them again with the stores of the test. The handler of the relay job keeps the
    // options of the relay.
    final relay = switch (registry.named(RelayJobOptions.name)?.create(dependencies)) {
      OutboxRelayHandler(:final options) => options,
      _ => hasJobs ? null : const RelayJobOptions(),
    };
    final limits = app.rateLimits;
    return _make(
      routes: app.routes,
      dependencies: dependencies,
      versions: app.versions,
      authenticator: app.authenticator,
      work: work ?? appWork,
      workDefaults: app.workDefaults,
      commitWhen: app.commitWhen,
      unbound: appUnbound,
      idempotency: IdempotencyKeys(
        store: idempotency == null ? null : (_) => idempotency,
        policy: app.idempotencyPolicy,
      ),
      effects: EffectHandling(
        registry: hasJobs
            ? EffectRegistry([
                for (final route in app.effectRegistry.routes)
                  if (route.name != EnqueueJob.routeName) route,
              ])
            : app.effectRegistry,
        outbox: outbox == null ? null : (_) => outbox,
        relay: relay,
        maxEffects: app.maxEffects,
      ),
      jobs: Jobs(
        registry: hasJobs
            ? JobRegistry([
                for (final job in registry.jobs)
                  if (job.name != RelayJobOptions.name) job,
              ], queues: registry.queues)
            : registry,
        store: jobStore == null ? null : (_) => jobStore,
      ),
      clock: clock,
      codecs: app.codecs,
      system: app.system,
      paging: app.paging,
      security: app.security,
      outgoing: app.contracts.outgoing,
      languages: Languages(messages: app.messages, others: app.languages, defaultLanguage: app.defaultLanguage),
      observability: observability,
      interceptors: interceptors,
      rateLimits:
          rateLimits ??
          switch (limits.offReason) {
            final reason? => MkRateLimits.none(reason: reason),
            null => MkRateLimits(
              defaults: limits.defaults,
              hooks: limits.hooks,
              onStoreFailure: limits.onStoreFailure,
              apiKeyIdOf: limits.apiKeyIdOf,
            ),
          },
      afterResponse: afterResponse,
      strict: strict,
      coverage: coverage,
      namespace: app.namespace,
      flags: app.flags,
      operations: operations == null ? app.operationsBuilder : (_) => operations,
    );
  }

  /// The paging policy of a test: one fixed key. Do not use this key in production.
  static const testPaging = PagingPolicy(keys: ['cadence-test-key-for-cursors-only-0000']);

  /// The app that `App.build` made.
  final App<D, D> app;

  /// The idempotency store of the app, or `null` if the app has no store.
  final IdempotencyStore? idempotency;

  /// The outbox store of the app, or `null` if the app has no store.
  final OutboxStore? outbox;

  /// The jobs of the app: the queue, the store and the runner, with the clock of the app.
  final MkJobs<D> jobs;

  /// The clock of the jobs and of the rate limits.
  MkClock get clock => jobs.clock;

  /// The rate limits of the app. Call `rateLimits.reset()` between tests that share the app.
  final MkRateLimits rateLimits;

  /// Each result that [send] got from the engine, in the sequence of the requests.
  List<Handled> get sent => .unmodifiable(_sent);
  final _sent = <Handled>[];

  /// The log lines of the app as records, in order, at each level, if the test did not give an `observability`.
  ///
  /// ```dart
  /// expect(app.logs, contains(hasLog(level: LogLevel.info, message: 'product.read')));
  /// ```
  final List<LogRecord> logs;

  /// Whether the checks of strict mode apply to each request.
  final bool strict;

  /// The record of the domain issues that the endpoints gave, or `null` if strict mode is off.
  final IssueCoverage? coverage;

  /// When `send` runs the after-response work of a request.
  final AfterResponseMode afterResponse;

  /// The after-response work that `send` kept in [AfterResponseMode.deferred], in the sequence of the requests.
  final _pending = <Future<void> Function()>[];

  var _count = 0;

  /// The dependencies of the app.
  D get dependencies => app.root;

  /// The startup warnings of the app.
  List<Issue> get warnings => app.warnings;

  /// Sends the [request] through the engine, and reads the response.
  ///
  /// Each request gets the next request id: `req_1`, `req_2` and so on. If the Data of the request does not encode,
  /// the test fails. If the request has a version with no source, the first source of the app adds it.
  ///
  /// The after-response work of the request, for example the `afterCommit` effects, is done before this method
  /// returns. Thus a test can check the work at once. In [AfterResponseMode.deferred], the work waits for [settle].
  Future<MkResponse> send(MkRequest request) async {
    final raw = switch (request.toRaw(codecs: app.codecs, versions: app.versions, requestId: 'req_${++_count}')) {
      Pass(:final value) => value,
      Fail(:final issues) => fail('$request does not encode:\n${_list(issues)}'),
    };
    final handled = await app.handle(raw);
    _sent.add(handled);
    if (handled.afterResponse case final work?) {
      switch (afterResponse) {
        case .beforeSendReturns:
          await work();
        case .deferred:
          _pending.add(work);
      }
    }
    if (strict) {
      coverage?.record(handled, app.routes);
      final problems = strictProblems(
        handled,
        app.routes,
        rateLimits: app.rateLimits,
        namespace: app.namespace,
      );
      if (problems.isNotEmpty) {
        fail(
          'Strict mode: $request gave ${handled.response.status}, and ${problems.length} problem(s):\n'
          '${problems.map((problem) => '  - $problem').join('\n')}\n'
          '${_thrown(handled.trace.requestId)}'
          'Give MkApp(strict: false) only to test a response that the app must not give.',
        );
      }
    }
    return MkResponse.read(handled, codecs: app.codecs, namespace: app.namespace);
  }

  /// Gives the message and the first frames of the stack of each exception that the request [requestId] threw.
  ///
  /// The text comes from the error lines of [logs]. If the request threw no exception, the text is empty.
  String _thrown(String requestId) => [
    for (final record in logs)
      if (record.fields case {'requestId': final String id, 'error': final String error} when id == requestId)
        [
          '  The exception: $error',
          if (record.fields['stackTrace'] case final String stack)
            for (final frame in stack.split('\n').where((line) => line.trim().isNotEmpty).take(_frames))
              '    ${frame.trim()}',
        ].join('\n'),
  ].map((text) => '$text\n').join();

  /// The number of the frames of a stack that a failure of strict mode shows.
  static const _frames = 5;

  /// Sends all [requests] at the same time, and gives the responses in the sequence of [requests].
  ///
  /// The requests get their ids in the sequence of [requests]. Their steps interleave at each `await`. Use this
  /// method to test that two requests do not share a unit of work. If one request fails the test, the result
  /// fails.
  Future<List<MkResponse>> sendConcurrently(List<MkRequest> requests) => Future.wait([
    for (final request in requests) send(request),
  ]);

  /// Makes an `OutboxRelay` with the root, the work, the outbox and the effects of the [app].
  ///
  /// Each parameter has the same meaning as in `OutboxRelay`. Give `eagerGrace: Duration.zero` to claim an eager
  /// entry at once. If the app has no outbox, the test fails.
  ///
  /// The default [clock] is the [MkClock] of the app, which the `FakeOutboxStore` also uses. Thus a retried effect
  /// becomes due after `clock.advance`.
  OutboxRelay<D, D> relay({
    int batch = 50,
    Duration lease = const Duration(minutes: 2),
    Duration eagerGrace = const Duration(seconds: 30),
    RetryPolicy retry = OutboxRelay.defaultRetry,
    Clock? clock,
  }) => switch (OutboxRelay.of(
    app,
    batch: batch,
    lease: lease,
    eagerGrace: eagerGrace,
    retry: retry,
    clock: clock ?? this.clock,
  )) {
    Pass(:final value) => value,
    Fail(:final issues) => fail('MkApp.relay: the app has no relay:\n${_list(issues)}'),
  };

  /// The number of requests whose after-response work waits for [settle].
  int get pending => _pending.length;

  /// Runs the after-response work that `send` kept, one request at a time, in the sequence of the requests.
  ///
  /// In [AfterResponseMode.beforeSendReturns], there is no kept work, and this method does nothing.
  Future<void> settle() async {
    while (_pending.isNotEmpty) {
      await _pending.removeAt(0)();
    }
  }

  static String _list(Issues issues) => issues.describe(prefix: '  - ');

  @override
  String toString() => 'MkApp(${app.routes.length} routes)';
}

/// The root of an app for each request, for `MkApp.of` with an app whose root is not its dependencies.
///
/// A request gets the root of the app, or the root that an interceptor gave with `withRoot`.
final class _Roots<R> {
  _Roots(this.root);

  /// The root of the app.
  final R root;

  /// The root that an interceptor gave, by the id of the request.
  final _given = <String, R>{};

  /// Gives the root of the request [requestId].
  R of(String requestId) => _given.containsKey(requestId) ? _given[requestId] as R : root;

  /// Keeps the [given] root of the request [requestId].
  void give(String requestId, R given) {
    if (identical(given, root) && !_given.containsKey(requestId)) return;
    _given[requestId] = given;
  }
}

/// The unit of work of an app with the root [R], for a test app whose root is the dependencies [T].
///
/// The work begins with the root of the request in [roots], not with the root of the test app.
final class _RootWork<R, T> implements UnitOfWork<T, T> {
  _RootWork(this.work, this.roots);

  /// The unit of work of the app.
  final UnitOfWork<R, T> work;

  /// The root of each request.
  final _Roots<R> roots;

  @override
  Future<Checked<Work<T>>> begin(T root, {required String requestId, WorkOptions options = const WorkOptions()}) =>
      work.begin(roots.of(requestId), requestId: requestId, options: options);

  @override
  RetryPolicy get retry => work.retry;

  @override
  T Function(T root)? get unbound => switch (work.unbound) {
    final make? => (_) => make(roots.root),
    null => null,
  };
}

/// An interceptor of an app with the root [R], for a test app whose root is the dependencies [T].
///
/// The interceptor gets the root of the request in [roots]. If it gives a different root to `next`, [roots] keeps it.
final class _RootInterceptor<R, T> implements Interceptor<T> {
  _RootInterceptor(this.interceptor, this.roots);

  /// The interceptor of the app.
  final Interceptor<R> interceptor;

  /// The root of each request.
  final _Roots<R> roots;

  @override
  Future<RawResponse> intercept(Exchange<T> exchange, Next<T> next) {
    final id = exchange.request.meta.requestId;
    return interceptor.intercept(
      Exchange<R>(
        request: exchange.request,
        endpoint: exchange.endpoint,
        pathParameters: exchange.pathParameters,
        root: roots.of(id),
        trace: exchange.trace,
        version: exchange.version,
      ),
      (given) {
        roots.give(id, given.root);
        return next(
          Exchange<T>(
            request: given.request,
            endpoint: given.endpoint,
            pathParameters: given.pathParameters,
            root: exchange.root,
            trace: given.trace,
            version: given.version,
          ),
        );
      },
    );
  }
}
