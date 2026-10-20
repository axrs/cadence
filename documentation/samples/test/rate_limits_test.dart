import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/guides/rate_limits.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

// #docregion test
void main() {
  final app = MkApp<Object?>(
    routes: sessionRoutes,
    dependencies: null,
    work: const UnitOfWork.none(reason: 'no store'),
    clock: MkClock(DateTime.utc(2026, 12, 9)),
    rateLimits: MkRateLimits(defaults: appLimits, hooks: limitHooks),
  );

  setUp(app.rateLimits.reset);

  MkRequest signIn(String email) => MkRequest.post('/sessions', data: {'email': email, 'password': 'secret'});

  test('the sixth attempt for one account gets 429, also with other letters, until the window ends', () async {
    for (var i = 0; i < 5; i++) {
      expect(await app.send(signIn('ana@example.com').from('192.0.2.${i + 1}')), hasStatus(204));
    }
    final res = await app.send(signIn('Ana@Example.com').from('192.0.2.9'));
    expect(res, allOf(hasProblem(status: 429), hasHeader('retry-after', isNotEmpty)));
    expect(res, hasIssue(code: 'cadence.rate_limited', params: containsPair('policy', 'per-email')));

    // The default algorithm weighs the previous window too. After two windows, the count is zero.
    app.clock.advance(const Duration(minutes: 30));
    expect(await app.send(signIn('ana@example.com')), hasStatus(204));
  });

  test('each response tells the client its limits', () async {
    final res = await app.send(signIn('bo@example.com'));
    expect(res, hasHeader('ratelimit-policy', [contains('"login-attempts";q=10;w=300')]));
    expect(res, hasHeader('ratelimit', isNotEmpty));
    expectRateLimitHeaders(app);
  });
}
// #enddocregion test
