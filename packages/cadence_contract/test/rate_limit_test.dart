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
    const quota = RateLimit.perTenant(100, every: CalendarWindow.month, name: 'monthly', kind: LimitKind.quota);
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
        algorithm: RateLimitAlgorithm.tokenBucket,
      ).effectiveAlgorithm,
      RateLimitAlgorithm.tokenBucket,
    );
  });

  test('problems lists each wrong value of a declaration', () {
    expect(const RateLimit.perIp(10, per: Duration(minutes: 1), name: 'per-ip').problems(), isEmpty);
    expect(const RateLimit.perIp(0, name: ' ', cost: 0).problems(), hasLength(4));
    expect(
      const RateLimit.perIp(1, per: Duration(days: 1), every: CalendarWindow.day, name: 'both').problems(),
      [contains('exactly one window')],
    );
    expect(const RateLimit.perIp(1, per: Duration.zero, name: 'zero').problems(), [contains('longer than 0')]);
    expect(const RateLimit.exempt(reason: '').problems(), [contains('reason')]);
  });

  test('toData describes the declaration for a snapshot', () {
    const plan = RateLimit.perTenant(
      1000,
      every: CalendarWindow.month,
      name: 'monthly-quota',
      kind: LimitKind.quota,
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
}
