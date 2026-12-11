import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cookbook_tenant_rate_limits/app.dart';
import 'package:cookbook_tenant_rate_limits/reports.dart';
import 'package:test/test.dart';

// #docregion statuses
/// Sends the [requests] to the [app], one after the other, and gives the status of each response.
Future<List<int>> _statuses<R>(MkApp<R> app, List<MkRequest> requests) async {
  final statuses = <int>[];
  await Future.forEach(requests, (request) async => statuses.add((await app.send(request)).status));
  return statuses;
}
// #enddocregion statuses

void main() {
  final app = MkApp<ReportsRoot>(
    routes: reportRoutes,
    deps: toolingRoot(),
    authenticator: const LocalAuthenticator(),
    work: const UnitOfWork.none(reason: 'the reports are read only'),
    clock: MkClock(DateTime.utc(2026, 12, 9)),
    rateLimits: MkRateLimits(defaults: tenantLimits, hooks: planHooks),
  );

  setUp(app.rateLimits.reset);

  MkRequest report(String user, String id) => MkRequest.get('/reports/$id').bearer('local-$user');

  // #docregion test
  test('the users of a free tenant share 10 requests in each minute, and other tenants do not count', () async {
    final shared = List.generate(10, (i) => report(i.isEven ? 'ana' : 'ben', 'rep_1'));
    expect(await _statuses(app, shared), everyElement(200));
    final res = await app.send(report('ben', 'rep_1'));
    expect(res, hasIssue(code: 'cadence.rate_limited', params: containsPair('policy', 'tenant-rate')));
    expect(await app.send(report('cy', 'rep_2')), hasStatus(200));
  });

  test('a pro tenant has a larger rate, but one user cannot use all of it', () async {
    expect(await _statuses(app, List.generate(30, (_) => report('cy', 'rep_2'))), everyElement(200));
    final res = await app.send(report('cy', 'rep_2'));
    expect(res, hasIssue(code: 'cadence.rate_limited', params: containsPair('policy', 'per-user')));
    expect(await app.send(report('di', 'rep_2')), hasStatus(200));
  });

  test('a free tenant that used its monthly calls waits for the next month', () async {
    final statuses = <int>[];
    await Future.forEach(List.generate(20, (minute) => minute), (_) async {
      statuses.addAll(await _statuses(app, List.generate(10, (_) => report('ana', 'rep_1'))));
      app.clock.advance(const Duration(minutes: 2));
    });
    expect(statuses, everyElement(200));
    final res = await app.send(report('ana', 'rep_1'));
    expect(res, hasIssue(code: 'cadence.quota_exceeded', params: containsPair('policy', 'monthly-calls')));

    app.clock.advance(DateTime.utc(2027).difference(app.clock.now()));
    expect(await app.send(report('ana', 'rep_1')), hasStatus(200));
  });
  // #enddocregion test

  test('an export has its own limit for each tenant', () async {
    final exports = List.generate(3, (_) => MkRequest.get('/reports/rep_2/export').bearer('local-cy'));
    expect(await _statuses(app, exports), everyElement(200));
    final res = await app.send(MkRequest.get('/reports/rep_2/export').bearer('local-di'));
    expect(res, hasIssue(code: 'cadence.rate_limited', params: containsPair('policy', 'exports')));
  });

  test('each response tells the client its limits', () async {
    final res = await app.send(report('ana', 'rep_1'));
    expect(res, hasHeader('ratelimit-policy', [contains('"tenant-rate";q=10;w=60')]));
    expect(
      await app.send(report('cy', 'rep_2')),
      hasHeader('ratelimit-policy', [contains('"tenant-rate";q=100;w=60')]),
    );
    expect(await app.send(report('ana', 'rep_2')), hasProblem(status: 404));
    expectRateLimitHeaders(app);
  });

  test('the app builds', () {
    expect(buildReportsApp(toolingRoot()).valueOrNull, isNotNull);
  });
}
