import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/testing/conventions.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  // #docregion conventions
  MkRequest cardRequest(String label) =>
      MkRequest.post('/cards', data: {'cardToken': 'tok_4242424242424242', 'label': label});

  MkApp<Set<String>> appOf({IssueCoverage? coverage, Observability? observability}) => MkApp(
    routes: cardRoutes,
    dependencies: <String>{},
    authenticator: MkAuthenticator.as('usr_ana'),
    coverage: coverage,
    observability: observability,
  );

  test('the cards API follows each convention', () async {
    final report = await expectConventions(
      appOf(),
      seeds: ConventionSeeds(
        idempotent: {
          'AddCard': IdempotentSeed(request: cardRequest('Work'), mutated: cardRequest('Home')),
        },
        snapshots: 'test/contracts/cards',
      ),
    );
    expect(report.ran, containsAll(['expectSecureDefaults', 'expectRedacted', 'expectIdempotent(AddCard)']));
  });
  // #enddocregion conventions

  // #docregion single
  test('one check at a time', () async {
    final app = appOf();
    await expectSecureDefaults(app);
    await expectRedacted(app); // No log line and no trace has the card token.
    await expectIdempotent(
      app,
      addCard,
      request: cardRequest('Work'), // With no key: the check adds a new key for each step.
      mutated: cardRequest('Home'),
    );
  });
  // #enddocregion single

  // #docregion coverage
  test('each path of AddCard stops at its node, and the coverage records the domain issues', () async {
    final coverage = IssueCoverage.memory();
    final app = appOf(coverage: coverage);
    MkRequest keyed(String label, String key) => cardRequest(label).idempotencyKey('key_${key * 16}');

    final noKey = await app.send(cardRequest('Work'));
    expect(noKey, hasIssue(code: 'cadence.required', pointer: '/header/idempotency-key'));
    expect(noKey.trace, haltedAt(Node.fromContent));
    expect((await app.send(keyed('Work', 'a'))).trace, visited([Node.checkIdempotency, Node.handle]));
    final taken = await app.send(keyed('Work', 'b'));
    expect(taken, hasIssue(code: 'cadence.conflict'));

    // A record has only the domain issues. The `422` of the missing key is an issue of the framework.
    final record = coverage.records.single;
    expect((record.endpoint, record.status, record.codes.join()), ('AddCard', 409, 'cadence.conflict'));
  });
  // #enddocregion coverage

  // #docregion telemetry
  test('the metrics have a bounded number of values for each dimension', () async {
    final telemetry = MkTelemetry();
    final app = appOf(observability: telemetry.observability);
    for (var i = 0; i < 20; i++) {
      await app.send(cardRequest('Card $i').idempotencyKey('key_${'$i'.padLeft(16, '0')}'));
    }
    expectBoundedCardinality(telemetry);
  });

  test('the metrics interceptor times each request', () async {
    final metrics = MkMetrics();
    final app = MkApp<Set<String>>(
      routes: cardRoutes,
      dependencies: <String>{},
      authenticator: MkAuthenticator.as('usr_ana'),
      interceptors: [MetricsInterceptor(metrics)],
    );
    await app.send(cardRequest('Work').idempotencyKey('key_0123456789abcdef'));
    expect(metrics, hasTimer('http.server.request.duration', count: 1));
  });
  // #enddocregion telemetry
}
