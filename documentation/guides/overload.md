# Overload protection: protect a slow endpoint

Keep a service fast when a few requests are slow or when too many arrive at once: limit the requests in flight of
a slow endpoint and of each tenant, and let a full process refuse work early with `503`.

## When to use it

A [rate limit](rate-limits.md) counts the requests in a window. It does not see how long each one runs. Ten slow
reports in a minute can hold each connection of the database pool, and then the cheap endpoints wait too. Each tool
below answers a different question:

| Tool | It limits | Use it when | Answer |
|---|---|---|---|
| [`RateLimit.perIp` and the other rates](rate-limits.md#what-each-limit-counts) | The requests of a caller in a window | A client sends too much over time: abuse, a login, a plan | 429 with `Retry-After` |
| [`RateLimit.concurrent`](rate-limits.md#requests-in-flight) by endpoint | The requests of one endpoint that run now | One endpoint is slow or heavy, and the others must keep working | 503 with `Retry-After` |
| `RateLimit.concurrent(by: .tenant)` or `.subject` | The requests of one caller that run now | One tenant must not take each slot of a shared endpoint | 429 with `Retry-After` |
| [`RequestLimits.inFlight`](security.md#load-shedding) | All the requests of the process | The process is full, and a fast `503` is better than a slow answer for each request | 503 with `Retry-After` |
| [A timeout](security.md#timeouts) | The time of one request | A request must not run longer than the client waits | 504 |

Use them together: a timeout ends one slow request, a concurrent limit keeps a slow endpoint in its lane, and
`inFlight` protects the process from everything else.

## Setup

A report reads many rows. Limit it by endpoint, with a small queue, and by tenant:

<!-- sample: ../samples/lib/guides/overload.dart#report -->
```dart
/// `GET /reports/:month`. The report reads many rows, so the endpoint limits the requests in flight:
///
/// - At most 4 reports run at the same time in each process. Two more wait for a maximum of 2 seconds. Each other
///   request gets `503` with `Retry-After: 2`.
/// - One tenant runs one report at a time. A second report of the same tenant gets `429` with `Retry-After: 1`.
const runReport = Endpoint<String>.get(
  '/reports/:month',
  name: 'RunReport',
  incoming: RequestContract(name: 'IncomingRunReport', read: _readMonth),
  authentication: .required,
  responses: {200: ResponseSpec.empty()},
  rateLimits: [
    RateLimit.concurrent(4, name: 'reports', queue: 2, wait: Duration(seconds: 2)),
    RateLimit.concurrent(1, name: 'reports-per-tenant', by: .tenant),
  ],
);
```

At most four reports run in each process. A cheap endpoint such as `GET /prices/:sku` has no limit, so it keeps its
connections and answers at once while the reports are full. The queue absorbs a short burst; a long queue only
makes each client wait longer, so keep it small and the `wait` shorter than the timeout of the client.

Then limit the whole process, and keep the readiness check out of the count:

<!-- sample: ../samples/lib/guides/overload.dart#limits -->
```dart
/// The limits of the process: at most 64 requests in flight. Each other request gets `503` with `Retry-After: 1`
/// before any work begins. Choose the number from a load test of one process.
const processLimits = RequestLimits.standard(inFlight: 64);
```

<!-- sample: ../samples/lib/guides/overload.dart#ready -->
```dart
/// `GET /ready`. The readiness check of the load balancer. `neverShed` keeps it out of `RequestLimits.inFlight`, so
/// a full process still answers it, and the load balancer does not remove the instance.
const ready = Endpoint<void>.get(
  '/ready',
  name: 'Ready',
  incoming: RequestContract(name: 'IncomingReady', read: _readNothing),
  authentication: .none,
  responses: {204: ResponseSpec.empty()},
);

/// The routes of the sample. The readiness route has `neverShed: true`.
const List<Route<Object?, ReportDeps>> reportRoutes = [
  Route<String, ReportDeps>.of(runReport, _reportHandler),
  Route<String, ReportDeps>.handle(getPrice, _getPrice),
  Route<void, ReportDeps>.handle(ready, _ready, neverShed: true),
];
```

Give `processLimits` to `SecurityPolicy.strict(limits: …)`. The
[admin routes](../operations/metrics-and-health.md#admin-routes) already have `neverShed`, so `GET /_admin/health`
also answers on a full process. If a full process failed its readiness check, the load balancer would remove it, and
the other instances would get its load too.

## How to choose the numbers

| Number | Start from | Then |
|---|---|---|
| `n` of a concurrent limit by endpoint | The connections of the pool that the endpoint may use, for example a quarter of the pool for a report. For work on the CPU, the number of cores | Watch `cadence.rate_limit.in_flight` under a load test. Lower `n` if the cheap endpoints get slower |
| `queue` and `wait` | 0 to `n` requests, and a `wait` of one or two seconds | A request that waits holds memory and a connection to the client. Keep the `wait` shorter than the timeout of the client |
| `n` by tenant or subject | 1 or 2 for a heavy export | Its request waits after the unit of work began, so keep its `queue` at 0 |
| `RequestLimits.inFlight` | The requests in flight of one process at its highest good throughput in a load test | Set it a little above that, so a normal peak is not refused |

Watch these gauges and counters (see [the standard metrics](../operations/metrics-and-health.md#the-standard-metrics)):

| Metric | Shows |
|---|---|
| `cadence.rate_limit.in_flight{endpoint, policy}` | The requests in flight of each concurrent limit. Near `n` for a long time: the endpoint is the bottleneck |
| `cadence.server.in_flight` | The requests in flight of the process, when `inFlight` is set |
| `cadence.rate_limited{endpoint, policy}` | The requests that a limit refused, also a concurrent limit |
| `cadence.issues{code=cadence.unavailable, status=503}` | The requests that a full endpoint or a full process refused |

An alert to start with: page when the rate of `503` with `cadence.unavailable` is more than 1% of the requests for
5 minutes. That means the service needs more instances, or a slow dependency holds the slots.

## Options

The options are on the pages of each tool:

- `RateLimit.concurrent(n, by:, queue:, wait:)`: [Rate limits, requests in flight](rate-limits.md#requests-in-flight).
- `RequestLimits.inFlight`, `inFlightRetryAfter` and `Route.neverShed`:
  [Security, load shedding](security.md#load-shedding).
- `Timeouts`: [Security, timeouts](security.md#timeouts).

## Issues and statuses

| Answer | Issue | When | The client should |
|---|---|---|---|
| 503 | `cadence.unavailable` | A concurrent limit by endpoint is full, or the process has `inFlight` requests | Wait `Retry-After`, then try again, maybe on another instance |
| 429 | `cadence.rate_limited` | A concurrent limit by a caller is full. `policy` names the limit, and `window` is its `wait` | Wait `Retry-After`. Send fewer requests at the same time |

Each answer has `Retry-After`: the `wait` of the concurrent limit, or `inFlightRetryAfter` for the process. Neither
answer ran the handler, so a client can send the same request again after the wait.

## Tests

`sendConcurrently` of `MkApp` sends requests at the same time. A slow dependency that waits for a `Completer` keeps
the requests in flight until the test ends them:

<!-- sample: ../samples/test/overload_test.dart#test -->
```dart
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
  deps: const ReportDeps(slowReport),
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
```

## On AWS Lambda

On Lambda one instance runs one request at a time, and the platform limits the concurrency of the function with
reserved concurrency. `RequestLimits.inFlight` then does nothing useful. A concurrent limit still counts in each
instance only, so a limit by endpoint of 4 never refuses a request there. To protect a database from Lambda, set the
reserved concurrency of the function, or put RDS Proxy in front of the database. A concurrent limit by tenant does
not work across instances either; use a [rate limit](rate-limits.md) with a shared store for a tenant.

## Limits

- Each process counts its own requests. With four instances and `n` of 4, 16 reports run at the same time. Divide
  the capacity of the database by the number of instances.
- The limits do not adapt to the latency of the service. Choose the numbers from a load test, and check them again
  when the service changes.
- A request that times out gets `504` at once, but the handler still runs. The request keeps its slot of the
  `concurrent` limits and of `inFlight` until the handler ends, so the limits count each handler that runs.
- A streamed body keeps its slot until the client reads it to the end or closes the connection. A slow reader of an
  export holds a slot; `Timeouts.write` closes a connection that does not read.
- A request with no route, and a preflight, are not counted by `inFlight`.
