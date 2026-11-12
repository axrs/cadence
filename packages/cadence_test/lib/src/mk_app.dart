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
  /// problem, so a test of an app with the namespace `shop` expects `shop.not_found`.
  factory MkApp({
    required List<Route<Object?, D>> routes,
    required D dependencies,
    VersionPolicy versions = const VersionPolicy.single(),
    Authenticator<D>? authenticator,
    UnitOfWork<D, D>? work,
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
    final built = App.build<D, D>(
      routes: routes,
      root: dependencies,
      versions: versions,
      work: work ?? (usesKeys || usesOutbox ? FakeUnitOfWork<D>() : null),
      commitWhen: commitWhen,
      idempotency: IdempotencyKeys(store: store == null ? null : (_) => store, policy: idempotency.policy),
      effects: EffectHandling(
        registry: effects.registry,
        outbox: outboxStore == null ? null : (_) => outboxStore,
        relay: effects.relay,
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
      operations: operations == null ? null : (_) => operations,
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
  /// The test app has the settings of the [app]: the routes, the root, the versions, the authenticator, the
  /// security, the codecs, the languages, the interceptors, the rate limits, the effects, the jobs and the
  /// namespace. Thus a setting that you add to the builder of the service is also in the tests.
  ///
  /// `MkApp.of` adds the parts of a test, the same as [MkApp.new]: the log lines in [logs], the [clock], strict mode,
  /// and a fake store for each store that the routes need. Give [work] to replace the unit of work of the [app], for
  /// example a `FakeUnitOfWork` in place of a work on a database. The other parameters have the same meaning as in
  /// [MkApp.new].
  factory MkApp.of(
    App<D, D> app, {
    UnitOfWork<D, D>? work,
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
    final limits = app.rateLimits;
    return MkApp(
      routes: app.routes,
      dependencies: app.root,
      versions: app.versions,
      authenticator: app.authenticator,
      work: work ?? app.work,
      commitWhen: app.commitWhen,
      idempotency: IdempotencyKeys(
        store: idempotency == null ? null : (_) => idempotency,
        policy: app.idempotencyPolicy,
      ),
      effects: EffectHandling(registry: app.effectRegistry, outbox: outbox == null ? null : (_) => outbox),
      jobs: Jobs(registry: app.jobRegistry, store: jobStore == null ? null : (_) => jobStore),
      clock: clock,
      codecs: app.codecs,
      system: app.system,
      paging: app.paging,
      security: app.security,
      outgoing: app.contracts.outgoing,
      languages: Languages(messages: app.messages, others: app.languages, defaultLanguage: app.defaultLanguage),
      observability: observability,
      interceptors: app.interceptors,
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
      operations: operations,
    );
  }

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
