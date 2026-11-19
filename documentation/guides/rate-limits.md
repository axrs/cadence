# Rate limits and quotas

Stop one client from using all of a service: limit the requests of an address, an account, a caller or a tenant
in a window of time, and sell larger quotas with larger plans. This page describes cadence 0.1, a pre-release.

## When to use it

| Kind | Window | Example | The client should |
|---|---|---|---|
| A rate | Short: seconds to hours | 10 sign-in attempts from one address in 5 minutes | Wait `Retry-After`, then try again |
| A quota | Long: a day or a month | 100 000 calls for each tenant in each month | Tell the user. A retry does not help |

## Setup

Put the limits of one endpoint on the endpoint. A sign-in limits each address and each account:

<!-- sample: ../samples/lib/guides/rate_limits.dart#endpoint -->
```dart
/// Gives the email of a sign-in, in lower case, from the decoded body. The limit runs before the contract parses
/// the body, so the function reads the data itself.
String? emailOf(RequestParts parts) => switch (parts.body?.data) {
  {'email': final String email} => email.toLowerCase(),
  _ => null,
};

/// `POST /sessions`. Ten attempts from one address in five minutes, and five attempts for one account in fifteen.
const signIn = Endpoint<IncomingSignIn>.post(
  '/sessions',
  name: 'SignIn',
  incoming: RequestContract(name: 'IncomingSignIn', read: _readSignIn, body: .required),
  authentication: .none,
  idempotency: Idempotency.notApplicable(reason: 'a second session is harmless'),
  rateLimits: [
    RateLimit.perIp(10, per: Duration(minutes: 5), name: 'login-attempts'),
    RateLimit.byRequest('per-email', emailOf, 5, per: Duration(minutes: 15)),
  ],
  responses: {204: ResponseSpec.empty()},
);
```

Put the limits of the whole service in `App.build(rateLimits: RateLimits(defaults: …))`. Each endpoint gets them,
added to its own. A quota whose size depends on the caller names a hook, and the app gives the function:

<!-- sample: ../samples/lib/guides/rate_limits.dart#app -->
```dart
/// The limits of the app: each endpoint also gets these defaults.
///
/// The quota of each tenant is 1000 calls in each month, or the number of its plan. The hook gives that number.
const appLimits = [
  RateLimit.perIp(300, per: Duration(minutes: 1), name: 'per-ip'),
  RateLimit.perTenant(
    1000,
    every: .month,
    name: 'monthly-quota',
    kind: .quota,
    sizedBy: LimitHook('plan-calls'),
  ),
];

/// The function of the hook `plan-calls`: the monthly calls of the plan of the caller.
final limitHooks = <String, RateLimitHook>{
  'plan-calls': RateLimitHook.size((ctx) => ctx.identity?.claims['plan'] == 'pro' ? 100000 : null),
};
```

```dart
App.build(
  rateLimits: RateLimits(defaults: appLimits, hooks: limitHooks, store: DynamoRateLimitStore(…)),
);
```

`App.build` fails for a hook with no function, for a limit name that occurs two times on one endpoint, and for a
limit that needs the caller on an endpoint that does not authenticate.

## What each limit counts

| Constructor | Counts each | Runs |
|---|---|---|
| `RateLimit.perIp` | Client address | Before authentication |
| `RateLimit.perApiKeyId` | API key id, after an API key authenticated the caller | After authentication |
| `RateLimit.byRequest(name, read, limit)` | Value that `read` gives from the request, for example the email | Before authentication |
| `RateLimit.perSubject` | Authenticated caller. An anonymous caller counts as its address | After authentication |
| `RateLimit.perTenant` | Tenant of the caller | After authentication |
| `RateLimit.byContext(name, hook, limit)` | Value that a key hook gives from the `RequestContext` | After authentication |
| `RateLimit.exempt(reason:)` | Nothing: the defaults of the app do not apply | — |

A limit before authentication protects the authenticator from a flood. A `read` function that gives `null` does
not count the request.

A limit by API key id counts only a key that the authenticator verified. The id of a key is not secret, so a caller
with a bad key must not use the limit of the owner of the key.

## The response

Each response of an endpoint with limits tells the client its limits:

```http
RateLimit-Policy: "login-attempts";q=10;w=300, "per-email";q=5;w=900
RateLimit: "per-email";r=0;t=840
Retry-After: 840
```

`RateLimit-Policy` lists each policy: the quota `q` in a window of `w` seconds. `RateLimit` gives the policy with
the least left: the remaining requests `r`, and the seconds `t` to the reset. A 429 also has `Retry-After`.

## Options

| Option | Default | What it does |
|---|---|---|
| `per` or `every` | Required, one of them | A window of a fixed length, or `CalendarWindow.day` or `month` in UTC |
| `cost` | 1 | How much one request uses, for example 5 for an expensive export |
| `algorithm` | Sliding window for a rate, fixed window for a quota | `RateLimitAlgorithm.tokenBucket` lets a short burst through |
| `kind` | `LimitKind.rate` | `LimitKind.quota` gives `cadence.quota_exceeded` |
| `sizedBy` | `null` | A size hook. If it gives `null`, the limit of the declaration applies |
| `onStoreFailure` | `RateLimitFailure.allow` | `allow` writes a warning, `deny` gives 503, `local` counts in the memory of the instance |

The sliding window weighs the count of the previous window, so a client that used all of a limit waits up to two
windows for the full limit again.

| Store | Package | Notes |
|---|---|---|
| `InMemoryRateLimitStore` | `cadence` | The default. Counts in one instance only: each instance has its own count |
| `DynamoRateLimitStore` | `cadence_aws` | Shared by each instance |

## Client address

The client address comes from the adapter, in `RequestMeta.clientIp`. Behind a load balancer or a CDN, the address
of the connection is the proxy. Configure the adapter to read the address from the header of the proxy, for
example `serveShelf(build, clientIp: ClientIp.fromForwarded(trustedHops: 1))`, or each client shares one
limit. A wrong `trustedHops` lets a client choose its own address. On AWS Lambda, the adapter reads the address
that API Gateway sets.

A request with no address still counts. Its limits by address share one counter, `ip:unknown`, so a client that
hides its address does not skip the limit.

A limit by address counts an IPv6 client by its `/64` network, not by its full address. One client usually has a
`/64`, and can send each request from a new address in it. An IPv4 address mapped to IPv6, for example
`::ffff:192.0.2.1`, counts as the IPv4 address.

## Issues and statuses

| Issue | Status | When |
|---|---|---|
| `cadence.rate_limited` | 429 | A rate is used. The params have `policy`, `limit`, `window` and `retryAfter` |
| `cadence.quota_exceeded` | 429 | A quota is used. The params have `policy`, `limit` and `resetsAt` |
| `cadence.unavailable` | 503 | The store failed, and `onStoreFailure` is `deny` |

## Tests

`MkRateLimits` keeps the counts in memory with the clock of the app, so a test moves the clock forward and does
not wait. Each `MkRequest` comes from `192.0.2.1`; `.from(ip)` changes it:

<!-- sample: ../samples/test/rate_limits_test.dart#test -->
```dart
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
```

`expectRateLimitHeaders(app)` checks that each response of an endpoint with limits had the headers. In a test that
is not about limits, use `MkRateLimits.none(reason:)`.

## Limits

- `InMemoryRateLimitStore` does not share the counts between instances. With more than one instance, use a shared
  store.
- A limit counts requests, not bytes or time.

