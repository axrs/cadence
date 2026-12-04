import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

String? _email(RequestParts parts) => parts.headers['x-email']?.first;

void main() {
  test('the key tells if the limit needs the identity', () {
    expect(const RateLimit.perIp(1, per: Duration(seconds: 1), name: 'a').key!.afterAuthentication, isFalse);
    expect(const RateLimit.byRequest('b', _email, 1, per: Duration(seconds: 1)).key!.afterAuthentication, isFalse);
    expect(const RateLimit.perSubject(1, per: Duration(seconds: 1), name: 'c').key!.afterAuthentication, isTrue);
    expect(
      const RateLimit.byContext('d', LimitHook('team'), 1, per: Duration(seconds: 1)).key!.afterAuthentication,
      isTrue,
    );
  });

  test('a quota counts in fixed windows, and a rate in sliding windows, unless the limit names an algorithm', () {
    const quota = RateLimit.perTenant(100, every: .month, name: 'monthly', kind: .quota);
    expect(quota.effectiveAlgorithm, RateLimitAlgorithm.fixedWindow);
    expect(
      const RateLimit.perIp(1, per: Duration(seconds: 1), name: 'a').effectiveAlgorithm,
      RateLimitAlgorithm.slidingWindow,
    );
    expect(
      const RateLimit.perIp(
        1,
        per: Duration(seconds: 1),
        name: 'a',
        algorithm: .tokenBucket,
      ).effectiveAlgorithm,
      RateLimitAlgorithm.tokenBucket,
    );
  });

  test('problems lists each wrong value of a declaration', () {
    expect(const RateLimit.perIp(10, per: Duration(minutes: 1), name: 'per-ip').problems(), isEmpty);
    expect(const RateLimit.perIp(0, name: ' ', cost: 0).problems(), hasLength(4));
    expect(
      const RateLimit.perIp(1, per: Duration(days: 1), every: .day, name: 'both').problems(),
      orderedEquals([contains('exactly one window')]),
    );
    expect(const RateLimit.perIp(1, per: .zero, name: 'zero').problems(), orderedEquals([contains('longer than 0')]));
    expect(const RateLimit.exempt(reason: '').problems(), orderedEquals([contains('reason')]));
  });

  test('toData describes the declaration for a snapshot', () {
    const plan = RateLimit.perTenant(
      1000,
      every: .month,
      name: 'monthly-quota',
      kind: .quota,
      sizedBy: LimitHook('plan-calls'),
    );
    expect(plan.toData(), {
      'name': 'monthly-quota',
      'key': 'tenant',
      'limit': 1000,
      'every': 'month',
      'algorithm': 'fixedWindow',
      'kind': 'quota',
      'sizedBy': 'plan-calls',
    });
    expect(plan.hooks, [const LimitHook('plan-calls')]);
    expect(const RateLimit.exempt(reason: 'health checks').toData(), {'exempt': 'health checks'});
    expect(const RateLimit.perIp(5, per: Duration(minutes: 1), name: 'a', cost: 2).toData(), containsPair('per', 60));
  });

  test('a concurrent limit counts the requests in flight, by endpoint by default', () {
    const limit = RateLimit.concurrent(4, name: 'exports', queue: 8, wait: Duration(milliseconds: 1500));
    expect(limit.isConcurrent, isTrue);
    expect(limit.key, RateLimitKey.endpoint);
    expect(RateLimitKey.endpoint.afterAuthentication, isFalse);
    expect(limit.problems(), isEmpty);
    expect(limit.toData(), {
      'name': 'exports',
      'key': 'endpoint',
      'limit': 4,
      'kind': 'concurrent',
      'queue': 8,
      'waitMs': 1500,
    });
    expect('$limit', 'RateLimit.concurrent(exports, by: endpoint)');
    expect(const RateLimit.perIp(1, per: Duration(seconds: 1), name: 'a').isConcurrent, isFalse);
  });

  test('problems lists each wrong value of a concurrent limit', () {
    const wrong = RateLimit.concurrent(0, name: 'x', by: .request, queue: -1, wait: .zero);
    expect(wrong.problems(), [
      'the limit of x is 0, but it must be 1 or more.',
      'the queue of x is -1, but it must be 0 or more.',
      'the wait of x is 0:00:00.000000, but it must be longer than 0.',
      'the limit x counts by request. A concurrent limit counts by endpoint, ip, apiKeyId, subject or tenant.',
    ]);
  });

  test('each constructor makes its kind, with the fields of the kind', () {
    const window = RateLimit.perIp(10, per: Duration(minutes: 1), name: 'calls');
    const concurrent = RateLimit.concurrent(4, name: 'exports', queue: 2);
    const exempt = RateLimit.exempt(reason: 'health check');
    expect(window, isA<WindowLimit>().having((limit) => limit.key, 'key', RateLimitKey.ip));
    expect(
      concurrent,
      isA<ConcurrentLimit>()
          .having((limit) => limit.wait, 'wait', const Duration(seconds: 1))
          .having((limit) => limit.queue, 'queue', 2),
    );
    expect(exempt, isA<ExemptLimit>().having((limit) => limit.reason, 'reason', 'health check'));
    expect([window.isConcurrent, concurrent.isConcurrent, exempt.isExempt], [false, true, true]);
  });
}
