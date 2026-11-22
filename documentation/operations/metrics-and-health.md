# Metrics, health checks and admin routes

Count and time each request with no code of the app, add metrics of your own, check the parts of the app for a
load balancer, and read it all on admin routes. This page describes cadence 0.1, a pre-release.

## When to use it

| You want | Use |
|---|---|
| Metrics in a backend, for example CloudWatch or an OpenTelemetry collector | An export in `Observability(metrics:)` |
| Metrics with no backend, in the process | `MetricRegistry` and `GET /_admin/metrics` |
| A liveness check | `GET /_admin/ping` |
| A readiness check of the database and other parts | `HealthCheck` values and `GET /_admin/health` |

## Setup

Make a `MetricRegistry`, give it to `Observability(metrics:)`, and add the admin routes. A load balancer can call
`ping` and `health` with no credentials:

<!-- sample: ../samples/lib/operations/health.dart#admin -->
```dart
/// The checks of the app. The store check fails if the store has more than [maxNotes] notes.
List<HealthCheck> notesChecks(NoteStore store, {int maxNotes = 10000}) => [
  HealthCheck.threshold('notes', count: () async => Pass(store.notes.length), max: maxNotes),
  HealthCheck('clock', () async => const Health.healthy()),
];

/// The routes of the app with the admin routes. A load balancer can call `ping` and `health` with no credentials.
/// The metrics and the info need an authenticated caller.
List<Route<Object?, NotesDeps>> routesWithAdmin(MetricRegistry registry, NoteStore store) => [
  Route.of(getNote, (deps) => GetNoteHandler(deps.notes)),
  ...adminRoutes<NotesDeps>(
    registry: registry,
    checks: notesChecks(store),
    info: const AppInfo(name: 'notes', version: '1.4.0'),
    open: {.ping, .health},
  ),
];

/// Adds a metric of the app to the [registry]: the number of notes, which the registry reads when it is asked.
void addNoteMetrics(MetricRegistry registry, NoteStore store) =>
    registry.gauge('notes.count', () => store.notes.length);
```

```dart
App.build(
  routes: routesWithAdmin(registry, store),
  observability: Observability(metrics: registry),
  …,
);
```

On shelf, `serveShelf(build, adminPort: 9090)` serves the admin routes on a second port, so a firewall can keep
them private. The main port then gives `404` for the paths under `/_admin`.

## The standard metrics

The [reference](../reference/policies-headers-metrics.md#standard-metrics) lists each standard metric with its
dimensions, from the code.

The engine records these metrics after each request, with no code of the app:

| Metric | Type | Dimensions |
|---|---|---|
| `http.server.request.duration` | Histogram, in milliseconds | method, route, status, version |
| `cadence.issues` | Counter | issue code, source, status |
| `cadence.settle` | Counter | outcome, policy |
| `cadence.work.retries` | Counter | endpoint |
| `cadence.effects` | Counter | type, mode, outcome |
| `cadence.idempotency` | Counter | endpoint, outcome |
| `cadence.rate_limited` | Counter | endpoint, policy |
| `cadence.version_used` | Counter | endpoint, version |
| `cadence.deprecated_used` | Counter | endpoint, field (`*` for each list index and map key) or version |
| `cadence.issues.undeclared` | Counter | endpoint, issue code |
| `cadence.contract_violations` | Counter | contract, direction |
| `http.client.request.duration` | Histogram, in milliseconds | service, method, status class, for each call with `ctx.outbound` |

Two gauges follow the requests in flight. The engine records each when its count changes:

| Metric | Type | Dimensions | When |
|---|---|---|---|
| `cadence.server.in_flight` | Gauge | None | `RequestLimits.inFlight` is set. See [load shedding](../guides/security.md#load-shedding) |
| `cadence.rate_limit.in_flight` | Gauge | endpoint, policy | An endpoint has a `RateLimit.concurrent`. See [requests in flight](../guides/rate-limits.md#requests-in-flight) |

A dimension never has a raw path, an id, a subject or a tenant: only a route template, an endpoint name, an issue
code, a version or an outcome. A method that the app does not know (`SystemPolicy.knownMethods`) is `_OTHER`, so a
client cannot add a series with a new method. `expectBoundedCardinality` checks your own metrics against the same rule. The
issue codes are also product signals: a dashboard of the top codes by endpoint shows where clients have problems.

## Exports

| Export | Package | Where the metrics go |
|---|---|---|
| `MetricRegistry` | `cadence` | Into the process, in the shape of Dropwizard Metrics |
| `MetricExport.stdout()` | `cadence` | One line for each measurement |
| `EmfMetricExport` | `cadence_aws` | CloudWatch, in the Embedded Metric Format of the log line. No agent on AWS Lambda |
| `MetricExport.composite([...])` | `cadence` | Each export in the list |

## The registry

| Type | Holds | Made with |
|---|---|---|
| `Counter` | A value that goes up or down | `registry.counter(name)` |
| `Gauge` | A value that a function reads when asked | `registry.gauge(name, () => value)` |
| `Meter` | A count, the mean rate, and the rates of 1, 5 and 15 minutes | `registry.meter(name)` |
| `Histogram` | Count, minimum, maximum, mean, deviation and the percentiles to p999 | `registry.histogram(name)` |
| `MetricTimer` | A meter and a histogram of durations in milliseconds | `registry.timer(name)` |

A histogram keeps 1028 samples, and the samples of the last 5 minutes have the most weight. The registry gives the
`status` of `http.server.request.duration` as its class (`2xx`, `4xx`), so the timers stay few. Each process has
its own registry, and on AWS Lambda it lives as long as one container. For metrics across instances, use an
export.

`breaker.registerIn(registry)` and `bulkhead.registerIn(registry)` add the gauges `cadence.breaker.state{name=…}`
(0 closed, 1 half open, 2 open) and `cadence.bulkhead.active{name=…}`.

## Admin routes

| Route | Gives |
|---|---|
| `GET /_admin/ping` | `200` with `pong`. It runs no check |
| `GET /_admin/health` | `200` with each result, or `503` with one `cadence.health_check_failed` issue for each failed check. `?only=<name>` runs one check |
| `GET /_admin/metrics` | The registry as JSON. `?filter=<prefix>` keeps the names with that prefix, and `?admin=true` adds the admin routes |
| `GET /_admin/info` | The name, the version, the API versions, the start time and the uptime |

| `adminRoutes` option | Default | What it does |
|---|---|---|
| `prefix` | `/_admin` | The start of each path |
| `registry`, `checks`, `info` | None | Leave one out to leave out its route |
| `open` | None | The routes that each caller can use. Each other route needs authentication |
| `authenticator` | The authenticator of the app | A static key for the admin routes, for example |
| `access` | `adminAccess`: the scope `cadence:admin` | The scopes that a caller needs for a closed route. An ordinary user of the app does not have `cadence:admin`, so the user gets `403` |

The admin routes are hidden: the OpenAPI document and the contract snapshot do not have them. They are also not
counted by `RequestLimits.inFlight`, so a full process still answers `ping` and `health`.

## Health checks

| Check | Healthy if |
|---|---|
| `HealthCheck(name, check, timeout:)` | Your function gives `Health.healthy()` in the time limit (5 seconds by default) |
| `HealthCheck.work(unitOfWork, root)` | A unit of work begins and rolls back |
| `HealthCheck.threshold(name, count:, max:)` | The count is `max` or less, for example the backlog of the outbox |
| `HealthCheck.breaker(breaker)` | Always. The message is the state of the [circuit breaker](../guides/outbound-calls.md#observe-the-breakers): `closed`, `half open` or `open for N more seconds` |

The checks run at the same time. A check that throws or is late is unhealthy.

## Tests

`MkMetrics` holds a registry on an `MkClock`, with matchers for each type. The [conventions page](../testing/conventions.md#telemetry)
shows it. The admin routes are routes, so test them with `MkApp`:

<!-- sample: ../samples/test/operations_health_test.dart#test -->
```dart
MkApp<NotesDeps> appOf(Authenticator<NotesDeps> authenticator) => MkApp(
  routes: routesWithAdmin(registry, store),
  dependencies: (notes: store),
  authenticator: authenticator,
  work: const UnitOfWork.none(reason: 'the notes are in memory'),
  observability: Observability(metrics: registry), // The engine adds the standard metrics.
);

setUp(() {
  store = NoteStore({'nte_1': const Note('Buy milk')});
  registry = MetricRegistry();
  addNoteMetrics(registry, store);
});

test('a load balancer calls ping and health with no credentials', () async {
  final app = appOf(MkAuthenticator.anonymous());
  expect(await app.send(MkRequest.get('/_admin/ping')), hasStatus(200));
  expect(await app.send(MkRequest.get('/_admin/health')), hasStatus(200));
  expect(await app.send(MkRequest.get('/_admin/metrics')), hasStatus(401));
});

test('a failed check gives 503 with one issue for each failed check', () async {
  for (var i = 0; i < 10001; i++) {
    store.notes['nte_x$i'] = const Note('more');
  }
  final res = await appOf(MkAuthenticator.anonymous()).send(MkRequest.get('/_admin/health'));
  expect(res, hasProblem(status: 503, issues: [hasIssue(code: 'cadence.health_check_failed')]));
});

test('an operator reads the metrics as JSON', () async {
  final app = appOf(MkAuthenticator.as('ops', scopes: {'cadence:admin'}));
  await app.send(MkRequest.get('/notes/nte_1'));
  final res = await app.send(MkRequest.get('/_admin/metrics'));
  expect(res, hasData(containsPair('gauges', containsPair('notes.count', {'value': 1}))));
  final timers = (res.data! as Map)['timers']! as Map;
  expect(timers.keys, contains('http.server.request.duration{method=GET,route=/notes/:noteId,status=2xx,version=1}'));
});
```

## Limits

- A `HealthCheck.work` on a store that opens its connection at the first statement passes when the database is
  down. Use a check that runs a statement.
- The stores have no counts of the outbox backlog or of the dead jobs. Give `threshold` a count function of your
  app.

