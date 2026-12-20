# Rate limits and quotas

Stop one client from using all of a service: limit the requests of an address, an account, a caller or a tenant
in a window of time, limit the requests in flight of a slow endpoint, and sell larger quotas with larger plans.

For a complete service that you can run, see the recipe
[Rate limits for each tenant](../cookbook/tenant-rate-limits.md).

## When to use it

| Kind | Window | Example | The client should |
|---|---|---|---|
| A rate | Short: seconds to hours | 10 sign-in attempts from one address in 5 minutes | Wait `Retry-After`, then try again |
| A quota | Long: a day or a month | 100 000 calls for each tenant in each month | Tell the user. A retry does not help |
| A concurrent limit | None: the requests in flight | 4 exports at the same time, and 2 for each tenant | Wait `Retry-After`, then try again |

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
| `RateLimit.concurrent(n, by:)` | Request in flight, for each endpoint (the default), address, API key id, subject or tenant | Before authentication by endpoint or address, else after |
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

## Requests in flight

A rate counts the requests in a window, not the requests that run now. A slow endpoint, for example an export, can
hold each connection of the database with few requests, and then the fast endpoints fail too.
`RateLimit.concurrent` lets at most `n` requests run at the same time:

<!-- sample: ../samples/lib/guides/rate_limits.dart#concurrent -->
```dart
/// The limits of a slow export. At most four exports run at the same time, and eight more wait for a maximum of two
/// seconds. One tenant has a maximum of two exports in flight.
const exportLimits = [
  RateLimit.concurrent(4, name: 'exports', queue: 8, wait: Duration(seconds: 2)),
  RateLimit.concurrent(2, name: 'exports-per-tenant', by: .tenant),
];
```

| Option | Default | What it does |
|---|---|---|
| `by` | `RateLimitKey.endpoint` | What has its own count: `endpoint`, `ip`, `apiKeyId`, `subject` or `tenant` |
| `queue` | 0 | How many requests wait for a free slot, first in, first out |
| `wait` | 1 second | How long a request in the queue waits. It is also the `Retry-After` of a refused request |

When the slots and the queue are full, or the wait ends, the request gets a problem with `Retry-After`:

- A limit by endpoint gives 503 `cadence.unavailable`. The endpoint is full; the client did nothing wrong.
- A limit by a caller (address, API key id, subject or tenant) gives 429 `cadence.rate_limited`, with the `wait` as
  the `window`. That caller sends too many requests at the same time.

A request keeps its slot until its response ends: also after an issue, an exception in the handler or a timeout.
A streamed body keeps the slot until the client reads the stream to its end or closes the connection.

Each process counts its own requests in memory, with no store. With four instances and `n` of 4, 16 requests run
at the same time. The gauge `cadence.rate_limit.in_flight` gives the requests in flight of each endpoint and policy;
a limit by subject or tenant gives the sum of its callers. A concurrent limit has no window, so it is not in the
`RateLimit-Policy` header.

A limit by endpoint or address waits before the interceptors and the unit of work begin, so a request in the queue
holds no connection of the database. A limit by API key id, subject or tenant needs the caller, so its request
waits after the unit of work began. Keep its `queue` at 0 if the unit of work holds a connection. A request that a
concurrent limit refuses is still counted by the rates of the same step.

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
| `cadence.rate_limited` | 429 | A rate is used, or a concurrent limit by a caller is full. The params have `policy`, `limit`, `window` and `retryAfter` |
| `cadence.quota_exceeded` | 429 | A quota is used. The params have `policy`, `limit` and `resetsAt` |
| `cadence.unavailable` | 503 | The store failed, and `onStoreFailure` is `deny`, or a concurrent limit by endpoint is full |

## Tests

`MkRateLimits` keeps the counts in memory with the clock of the app, so a test moves the clock forward and does
not wait. Each `MkRequest` comes from `192.0.2.1`; `.from(ip)` changes it:

<!-- sample: ../samples/test/rate_limits_test.dart#test -->
```dart
void main() {
  final app = MkApp<Object?>(
    routes: sessionRoutes,
    deps: null,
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
- A concurrent limit counts in each process, not across the instances.
- A rate limit protects the service from one caller. To protect it from the total load, see [overload](overload.md).
