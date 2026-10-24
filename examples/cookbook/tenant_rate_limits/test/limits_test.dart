import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cookbook_tenant_rate_limits/app.dart';
import 'package:cookbook_tenant_rate_limits/reports.dart';
import 'package:test/test.dart';

void main() {
  final app = MkApp<ReportsRoot>(
    routes: reportRoutes,
    dependencies: toolingRoot(),
    authenticator: const LocalAuthenticator(),
    work: const UnitOfWork.none(reason: 'the reports are read only'),
    clock: MkClock(DateTime.utc(2026, 12, 9)),
    rateLimits: MkRateLimits(defaults: tenantLimits, hooks: planHooks),
  );

  setUp(app.rateLimits.reset);

  MkRequest report(String user, String id) => MkRequest.get('/reports/$id').bearer('local-$user');

  // #docregion test
  test('the users of a free tenant share 10 requests in each minute, and other tenants do not count', () async {
    for (var i = 0; i < 10; i++) {
      expect(await app.send(report(i.isEven ? 'ana' : 'ben', 'rep_1')), hasStatus(200));
    }
    final res = await app.send(report('ben', 'rep_1'));
    expect(res, hasIssue(code: 'cadence.rate_limited', params: containsPair('policy', 'tenant-rate')));
    expect(await app.send(report('cy', 'rep_2')), hasStatus(200));
  });

  test('a pro tenant has a larger rate, but one user cannot use all of it', () async {
    for (var i = 0; i < 30; i++) {
      expect(await app.send(report('cy', 'rep_2')), hasStatus(200));
    }
    final res = await app.send(report('cy', 'rep_2'));
    expect(res, hasIssue(code: 'cadence.rate_limited', params: containsPair('policy', 'per-user')));
    expect(await app.send(report('di', 'rep_2')), hasStatus(200));
  });

  test('a free tenant that used its monthly calls waits for the next month', () async {
    for (var minute = 0; minute < 20; minute++) {
      for (var i = 0; i < 10; i++) {
        expect(await app.send(report('ana', 'rep_1')), hasStatus(200));
      }
      app.clock.advance(const Duration(minutes: 2));
    }
    final res = await app.send(report('ana', 'rep_1'));
    expect(res, hasIssue(code: 'cadence.quota_exceeded', params: containsPair('policy', 'monthly-calls')));

    app.clock.advance(DateTime.utc(2027).difference(app.clock.now()));
    expect(await app.send(report('ana', 'rep_1')), hasStatus(200));
  });
  // #enddocregion test

  test('an export has its own limit for each tenant', () async {
    for (var i = 0; i < 3; i++) {
      expect(await app.send(MkRequest.get('/reports/rep_2/export').bearer('local-cy')), hasStatus(200));
    }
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
