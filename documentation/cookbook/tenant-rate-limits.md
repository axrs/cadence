# Rate limits for each tenant

Give each tenant a rate and a monthly quota from its plan, keep one user from using all of the rate of the tenant, and
give an expensive endpoint its own limit. The code is in
[`examples/cookbook/tenant_rate_limits`](../../examples/cookbook/tenant_rate_limits).

## The problem

A service sells plans to companies. Each company is a tenant with many users. A tenant on the free plan must not
slow down the tenants that pay. The plan of a tenant sets how many requests it can do, and a tenant can change
its plan at any time. One user of a tenant must not use all of the limit of the tenant.

## The solution

| Limit | Counts each | Size | Kind |
|---|---|---|---|
| `per-user` | User | 30 in each minute | Rate |
| `tenant-rate` | Tenant | From the plan: 10 or 100 in each minute | Rate |
| `monthly-calls` | Tenant | From the plan: 200 or 100 000 in each calendar month | Quota |
| `exports` | Tenant, on `ExportReport` only | 3 in each hour | Rate |

- The authenticator adds the tenant and its plan to the identity. A limit by tenant counts by `Identity.tenant`.
  A caller with no tenant does not count against a limit by tenant.
- A size hook reads the plan from the identity, so a new plan applies at the next request.
- The limits of the app are defaults of each endpoint. An endpoint adds its own limits.
- A used rate gives `429` with `cadence.rate_limited` and `Retry-After`. A used quota gives `429` with
  `cadence.quota_exceeded` and the time when the quota starts again.

## The code

The limits of the app, and the hooks that give their sizes:

<!-- sample: ../../examples/cookbook/tenant_rate_limits/lib/app.dart#limits -->
```dart
/// The limits of each endpoint of the app.
///
/// - `per-user`: one user cannot use all of the rate of the tenant.
/// - `tenant-rate`: the requests of the tenant in each minute. The hook `plan-rate` gives the size from the plan.
/// - `monthly-calls`: the quota of the tenant in each month. The hook `plan-calls` gives the size from the plan.
const tenantLimits = [
  RateLimit.perSubject(30, per: Duration(minutes: 1), name: 'per-user'),
  RateLimit.perTenant(10, per: Duration(minutes: 1), name: 'tenant-rate', sizedBy: LimitHook('plan-rate')),
  RateLimit.perTenant(
    200,
    every: .month,
    name: 'monthly-calls',
    kind: .quota,
    sizedBy: LimitHook('plan-calls'),
  ),
];

/// The functions of the hooks. The authenticator puts the plan of the tenant in the claim `plan`.
final planHooks = <String, RateLimitHook>{
  'plan-rate': RateLimitHook.size((ctx) => _planOf(ctx)?.rate),
  'plan-calls': RateLimitHook.size((ctx) => _planOf(ctx)?.monthlyCalls),
};

Plan? _planOf(RequestContext ctx) => switch (ctx.identity?.claims['plan']) {
  // The map of the names gives `null` for an unknown name. `byName` throws.
  // ignore: avoid-enum-values-by-index
  final String name => Plan.values.asNameMap()[name],
  _ => null,
};
```

The authenticator adds the tenant and the plan:

<!-- sample: ../../examples/cookbook/tenant_rate_limits/lib/app.dart#auth -->
```dart
/// Finds the user of a bearer token in a fixed table, and adds the tenant and its plan to the identity.
///
/// Warning: Do not use this authenticator in production. The tokens are fixed texts. Use it only on a local machine
/// and in tests. A real authenticator reads the tenant from a claim of the token.
final class LocalAuthenticator implements Authenticator<ReportsRoot> {
  /// Makes the authenticator.
  const LocalAuthenticator();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, ReportsRoot deps) async {
    final header = request.header('authorization');
    if (header == null) return const Anonymous();
    final subject = header.startsWith('Bearer local-') ? header.substring(13) : null;
    final tenant = deps.users[subject];
    final plan = deps.plans[tenant];
    if (subject == null || tenant == null || plan == null) {
      return Refused(Issues.single(const AuthenticationInvalid('the token is not known')));
    }
    return Authenticated(
      Identity(
        subject: subject,
        issuer: 'reports-local',
        kind: .user,
        tenant: tenant,
        claims: {'plan': plan.name},
      ),
    );
  }
}
```

The expensive endpoint has one more limit:

<!-- sample: ../../examples/cookbook/tenant_rate_limits/lib/reports.dart#export -->
```dart
/// `GET /reports/:reportId/export`: an expensive export. A tenant can do 3 in each hour. The limits of the app also
/// apply.
const exportReport = Endpoint<String>.get(
  '/reports/:reportId/export',
  name: 'ExportReport',
  incoming: RequestContract(name: 'IncomingExportReport', read: _readReportId),
  authentication: .required,
  description: 'Export a report of the tenant of the caller.',
  rateLimits: [RateLimit.perTenant(3, per: Duration(hours: 1), name: 'exports')],
  responses: {200: ResponseSpec.of(Report.contract)},
  issues: {NotFound.info},
);
```

`buildReportsApp` gives the limits to `App.build(rateLimits: RateLimits(defaults: tenantLimits, hooks: planHooks))`.
`App.build` fails for a hook with no function.

## The tests

`MkRateLimits` counts in memory with the clock of the app, so a test moves the clock forward and does not wait:

<!-- sample: ../../examples/cookbook/tenant_rate_limits/test/limits_test.dart#test -->
```dart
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
```

The helper `_statuses` sends the requests one after the other, and gives the status of each response:

<!-- sample: ../../examples/cookbook/tenant_rate_limits/test/limits_test.dart#statuses -->
```dart
/// Sends the [requests] to the [app], one after the other, and gives the status of each response.
Future<List<int>> _statuses<R>(MkApp<R> app, List<MkRequest> requests) async {
  final statuses = <int>[];
  await Future.forEach(requests, (request) async => statuses.add((await app.send(request)).status));
  return statuses;
}
```

The recipe also tests the limit of the exports, and that each response has the `RateLimit-Policy` and `RateLimit`
headers with the sizes of the plan.

## Variations

- **More than one instance.** The default store counts in the memory of each instance. Give a shared store, for
  example `RateLimits(store: DynamoRateLimitStore(…))` of `cadence_aws`.
- **An endpoint with no limits.** A health check takes `RateLimit.exempt(reason: 'the load balancer')`.
- **A cost for each request.** A limit with `cost: 5` uses 5 for each request on its endpoint.
- **A limit by API key.** `RateLimit.perApiKeyId` counts after the authenticator verifies the key. A request with a
  bad key gets `401` and does not count for the owner of the key. To stop a flood of bad keys, add
  `RateLimit.perIp`.

## See also

- [Rate limits and quotas](../guides/rate-limits.md).
