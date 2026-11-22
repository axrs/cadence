import 'dart:async';

import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/guides/overload.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// Reads the tenant from `x-tenant`. A test authenticator only: a real app verifies a token.
final class TenantHeader implements Authenticator<ReportDeps> {
  const TenantHeader();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, ReportDeps dependencies) async =>
      switch (request.header('x-tenant')) {
        null => const Anonymous(),
        final tenant => Authenticated(Identity(subject: 'user-$tenant', issuer: 'test', kind: .user, tenant: tenant)),
      };
}

// #docregion test
/// The reports that run now. Complete one to end its report.
final running = <Completer<void>>[];

/// A slow report: it waits until the test completes it.
Future<String> slowReport(String tenant, String month) async {
  final done = Completer<void>();
  running.add(done);
  await done.future;
  return 'tenant,month\n$tenant,$month\n';
}

/// Ends each report that runs now, until no report waits.
Future<void> finishReports() async {
  while (running.any((done) => !done.isCompleted)) {
    for (final done in running) {
      if (!done.isCompleted) done.complete();
    }
    await pumpEventQueue();
  }
}

MkApp<ReportDeps> reportApp({RequestLimits limits = const RequestLimits.standard()}) => MkApp<ReportDeps>(
  routes: reportRoutes,
  dependencies: const ReportDeps(slowReport),
  authenticator: const TenantHeader(),
  security: SecurityPolicy.strict(limits: limits),
);

MkRequest report(String tenant) => MkRequest.get('/reports/2026-11').header('x-tenant', tenant);

void main() {
  setUp(running.clear);

  test('4 reports run, 2 wait, the next gets 503, and a cheap read still answers', () async {
    final app = reportApp();
    final all = app.sendConcurrently([for (var i = 1; i <= 7; i++) report('t$i')]);
    await pumpEventQueue();
    expect(running, hasLength(4));

    final price = await app.send(MkRequest.get('/prices/sku-1').header('x-tenant', 't1'));
    expect(price, hasStatus(200));

    await finishReports();
    final responses = await all;
    expect([for (final res in responses) res.status], [200, 200, 200, 200, 200, 200, 503]);
    expect(responses.last, allOf(hasHeader('retry-after', ['2']), hasIssue(code: 'cadence.unavailable')));
  });

  test('one tenant runs one report at a time: the second gets 429', () async {
    final app = reportApp();
    final all = app.sendConcurrently([report('acme'), report('acme')]);
    await pumpEventQueue();
    await finishReports();
    final [first, second] = await all;
    expect(first, hasStatus(200));
    expect(second, allOf(hasStatus(429), hasHeader('retry-after', ['1'])));
    expect(second, hasIssue(code: 'cadence.rate_limited', params: containsPair('policy', 'reports-per-tenant')));
  });

  test('a full process sheds load with 503, and the readiness check still answers', () async {
    final app = reportApp(limits: const RequestLimits.standard(inFlight: 2));
    final all = app.sendConcurrently([report('t1'), report('t2')]);
    await pumpEventQueue();

    final price = await app.send(MkRequest.get('/prices/sku-1').header('x-tenant', 't3'));
    expect(price, allOf(hasStatus(503), hasHeader('retry-after', ['1'])));
    expect(price.trace.terminalNode, Node.isOverloaded);
    expect(await app.send(MkRequest.get('/ready')), hasStatus(204));

    await finishReports();
    expect([for (final res in await all) res.status], [200, 200]);
    expect(await app.send(MkRequest.get('/prices/sku-1').header('x-tenant', 't3')), hasStatus(200));
  });
}
// #enddocregion test
