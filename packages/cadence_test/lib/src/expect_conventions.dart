/// One check that runs each convention check that applies to an app.
library;

import 'dart:async';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart' show fail;

import 'contract_snapshots.dart';
import 'expect_idempotent.dart';
import 'expect_pagination.dart';
import 'expect_redacted.dart';
import 'expect_secure_defaults.dart';
import 'job_matchers.dart';
import 'mk_app.dart';
import 'mk_rate_limits.dart';
import 'mk_request.dart';

/// The requests of `expectIdempotent` for one endpoint.
final class IdempotentSeed {
  /// Makes the seed. Each parameter has the same meaning as in `expectIdempotent`.
  const IdempotentSeed({required this.request, required this.mutated, this.failing});

  /// The request that gives a `2xx`.
  final MkRequest request;

  /// The request that is different from [request], with the same key.
  final MkRequest mutated;

  /// A request that gives a `4xx`, or `null`.
  final MkRequest? failing;
}

/// The data of `expectPagination` for one endpoint.
final class PageSeed {
  /// Makes the seed. Each parameter has the same meaning as in `expectPagination`.
  const PageSeed({required this.seed, this.insert, this.request});

  /// Puts the given count of items in the store.
  final FutureOr<void> Function(int count) seed;

  /// Adds items after the first page, or `null`.
  final FutureOr<void> Function()? insert;

  /// The request of the first page, or `null` for a `GET` of the path.
  final MkRequest? request;
}

/// The data that the checks of `expectConventions` need from the app.
final class ConventionSeeds {
  /// Makes the seeds.
  ///
  /// - [authenticate]: adds credentials to a request, for the checks that go past the authentication.
  /// - [allow]: the failures of `expectSecureDefaults` that the team allows on purpose.
  /// - [idempotent]: the requests of each endpoint that uses idempotency keys, by the name of the endpoint.
  /// - [pages]: the data of each endpoint with paging, by the name of the endpoint.
  /// - [snapshots]: the folder of the contract snapshots, or `null` to skip `expectContractSnapshots`.
  const ConventionSeeds({
    this.authenticate,
    this.allow = const {},
    this.idempotent = const {},
    this.pages = const {},
    this.snapshots = 'test/contracts',
  });

  /// Adds credentials to a request, or `null`.
  final MkRequest Function(MkRequest request)? authenticate;

  /// The failures of `expectSecureDefaults` that the team allows.
  final Map<SecureRule, Set<String>> allow;

  /// The requests of `expectIdempotent`, by the name of the endpoint.
  final Map<String, IdempotentSeed> idempotent;

  /// The data of `expectPagination`, by the name of the endpoint.
  final Map<String, PageSeed> pages;

  /// The folder of the contract snapshots, or `null`.
  final String? snapshots;
}

/// The checks that `expectConventions` ran, and the checks that it skipped, with the reason.
final class ConventionReport {
  /// Makes the report.
  const ConventionReport(this.ran, this.skipped);

  /// The checks that ran and passed, for example `expectIdempotent(CreateProduct)`.
  final List<String> ran;

  /// The checks that did not run, each with its reason.
  final List<String> skipped;

  @override
  String toString() => [
    'expectConventions ran ${ran.length} check(s): ${ran.join(', ')}',
    if (skipped.isNotEmpty) 'and skipped ${skipped.length}:\n${skipped.map((skip) => '  - $skip').join('\n')}',
  ].join('\n');
}

/// Runs each convention check that applies to [app], and gives the report.
///
/// The checks are:
///
/// 1. `expectSecureDefaults` on each route.
/// 2. `expectRedacted` on each route.
/// 3. `expectContractSnapshots` of the routes and the effects, in the folder `seeds.snapshots`.
/// 4. The rate-limit headers: one request to each route with limits.
/// 5. `expectIdempotent` for each endpoint that uses idempotency keys in a header.
/// 6. `expectPagination` for each endpoint with paging.
/// 7. `expectJobContracts`, if the app has jobs.
///
/// A check that needs a seed, and has none, is in `ConventionReport.skipped`, with its reason. The function prints
/// the report, so a skipped check is never silent. If a check fails, the test fails. Before each check, the function
/// removes the counts of the rate limits, so the requests of one check do not limit the next check.
///
/// ```dart
/// test('the shop follows the conventions', () => expectConventions(app, seeds: shopSeeds));
/// ```
Future<ConventionReport> expectConventions<D>(MkApp<D> app, {ConventionSeeds seeds = const ConventionSeeds()}) async {
  final run = _ConventionRun<D>(app, seeds);
  await run.run(
    'expectSecureDefaults',
    () => expectSecureDefaults(app, authenticate: seeds.authenticate, allow: seeds.allow),
  );
  await run.run('expectRedacted', () => expectRedacted(app, authenticate: seeds.authenticate));
  await run.snapshots();
  await run.rateLimitHeaders();
  for (final route in app.app.routes) {
    await run.idempotent(route.endpoint);
  }
  for (final route in app.app.routes) {
    await run.pagination(route.endpoint);
  }
  if (app.app.jobRegistry.jobs.isNotEmpty) await run.run('expectJobContracts', () => expectJobContracts(app.app));
  final report = ConventionReport(List.unmodifiable(run.ran), List.unmodifiable(run.skipped));
  print(report);
  return report;
}

/// One run of [expectConventions]. It keeps the names of the checks that ran and of the checks that it skipped.
final class _ConventionRun<D> {
  _ConventionRun(this.app, this.seeds);

  /// The app under test.
  final MkApp<D> app;

  /// The seeds of the checks.
  final ConventionSeeds seeds;

  /// The names of the checks that ran.
  final ran = <String>[];

  /// The names of the checks that did not run, each with its reason.
  final skipped = <String>[];

  /// Resets the rate limits, runs the [check], and records its [name].
  Future<void> run(String name, FutureOr<void> Function() check) async {
    app.rateLimits.reset();
    await check();
    ran.add(name);
  }

  /// Runs `expectAppSnapshots`, if the seeds give the folder of the snapshots.
  Future<void> snapshots() async {
    final dir = seeds.snapshots;
    if (dir == null) return skipped.add('expectContractSnapshots: ConventionSeeds.snapshots is null');
    // Read the namespace from the app, as `cadence check` does.
    await run('expectContractSnapshots', () => expectAppSnapshots(app.app, dir: dir));
  }

  /// Checks the rate-limit headers of each route with a rate limit that is not `concurrent`.
  Future<void> rateLimitHeaders() async {
    final core = app.app;
    final limited = [
      for (final route in core.routes)
        if (core.rateLimits.of(route.endpoint).any((limit) => limit is! ConcurrentLimit)) route.endpoint,
    ];
    if (limited.isEmpty) return skipped.add('the rate-limit headers: no route has rate limits');
    await run('the rate-limit headers', () => _checkRateLimitHeaders(app, limited, seeds.authenticate));
  }

  /// Runs `expectIdempotent` on the [endpoint], if it uses keys in a header and the seeds have a seed for it.
  Future<void> idempotent(Endpoint<Object?> endpoint) async {
    if (!endpoint.idempotency.usesKeys) return;
    final name = 'expectIdempotent(${endpoint.name})';
    if (endpoint.idempotency.key is! HeaderKeySource) {
      return skipped.add('$name: the key is in the body. Use expectWebhookConvention of cadence_webhooks');
    }
    final seed = seeds.idempotent[endpoint.name];
    if (seed == null) {
      return skipped.add('$name: no seed. Give ConventionSeeds(idempotent: {${endpoint.name}: IdempotentSeed(…)})');
    }
    await run(
      name,
      () => expectIdempotent(app, endpoint, request: seed.request, mutated: seed.mutated, failing: seed.failing),
    );
  }

  /// Runs `expectPagination` on the [endpoint], if it gives a page and the seeds have a seed for it.
  Future<void> pagination(Endpoint<Object?> endpoint) async {
    if (endpoint.paging == null || !endpoint.respondsWithPage) return;
    final name = 'expectPagination(${endpoint.name})';
    final seed = seeds.pages[endpoint.name];
    if (seed == null) {
      return skipped.add('$name: no seed. Give ConventionSeeds(pages: {${endpoint.name}: PageSeed(…)})');
    }
    await run(name, () => expectPagination(app, endpoint, seed: seed.seed, insert: seed.insert, request: seed.request));
  }
}

/// Sends one request to each endpoint in [limited], and fails if a response breaks a rule of the headers.
Future<void> _checkRateLimitHeaders<D>(
  MkApp<D> app,
  List<Endpoint<Object?>> limited,
  MkRequest Function(MkRequest request)? authenticate,
) async {
  final results = <Handled>[];
  for (final endpoint in limited) {
    final path = endpoint.path.replaceAllMapped(RegExp(r':(\w+)'), (match) => 'x');
    final request = MkRequest(endpoint.method, path);
    final raw = (authenticate?.call(request) ?? request).toRaw(codecs: app.app.codecs, versions: app.app.versions);
    switch (raw) {
      case Pass(:final value):
        final handled = await app.app.handle(value);
        await handled.afterResponse?.call();
        results.add(handled);
      case Fail(:final issues):
        fail('expectConventions: the request to ${endpoint.name} does not encode: $issues');
    }
  }
  final problems = rateLimitHeaderProblems(results);
  if (problems.isNotEmpty) {
    fail('the rate-limit headers have ${problems.length} problem(s):\n${problems.map((p) => '  - $p').join('\n')}');
  }
}
