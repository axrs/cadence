# The checklist for production

Check these settings before a service takes traffic. Each line links to the page that explains the setting.

## Serve

- [ ] Listen on each interface, and take the address of the client from the load balancer. With
      `ClientIp.socket()`, each client has the address of the load balancer, so each rate limit by IP is shared.
- [ ] Put the admin routes on a private port with `adminPort`, or open only `ping` and `health`. See
      [admin routes](metrics-and-health.md#admin-routes).
- [ ] Give the open requests time to finish when the platform stops the process. `serveShelf` stops on `SIGINT`
      and `SIGTERM`, and waits `shutdownTimeout` (10 seconds by default). Make it shorter than the grace period of
      the platform, for example 25 seconds for a grace period of 30 seconds.

<!-- sample: ../samples/lib/operations/production.dart#serve -->
```dart
/// Serves the notes behind one load balancer, with the admin routes on a private port.
///
/// The server listens on each interface, and takes the address of the client from the load balancer. After
/// `SIGTERM`, it gives the open requests 25 seconds to finish.
Future<void> serveInProduction(NotesDeps root) => serveShelf(
  () async => buildNotesApp(root),
  host: '0.0.0.0',
  port: 8080,
  clientIp: const ClientIp.fromForwarded(trustedHops: 1),
  adminPort: 9090,
  shutdownTimeout: const Duration(seconds: 25),
);
```

## Limits

- [ ] Keep `SecurityPolicy.strict()`, the default, and examine each setting that you change. `cadence dev` uses
      `SecurityPolicy.relaxed()`: do not give it to a production app. See
      [security defaults](../guides/security.md).
- [ ] Set `RequestLimits.bodyBytes` for each endpoint that takes uploads or large bodies. The default is 1 MiB.
- [ ] Set `RequestLimits.timeouts.request` shorter than the timeout of the load balancer. The default is 30 seconds.
- [ ] On a server, set `RequestLimits.inFlight` to the number of requests that one process can run, so a full
      process sheds load with 503 in place of slow answers for each request. See
      [load shedding](../guides/security.md#load-shedding).
- [ ] Set `ServerTimeouts.idle` longer than the idle time of the load balancer. The default is 60 seconds, the same
      as an AWS Application Load Balancer. See [timeouts](../guides/security.md#timeouts).
- [ ] Add a rate limit to each endpoint that a client can call with no cost, for example a login or a search. See
      [rate limits](../guides/rate-limits.md).
- [ ] If you need a maintenance mode, give `SystemPolicy.isServiceAvailable`. It gives `503` with
      `Retry-After`, before the engine looks at the route:

<!-- sample: ../samples/lib/operations/production.dart#available -->
```dart
/// Gives `503` with `Retry-After` while the [maintenance] flag is on. The check is quick and does no I/O.
SystemPolicy maintenancePolicy(bool Function() maintenance) => SystemPolicy(
  isServiceAvailable: () =>
      maintenance() ? Fail(Issues.single(const Unavailable(retryAfter: Duration(minutes: 5)))) : Checked.ok,
);
```

## Effects and jobs

- [ ] Run the relay of the outbox, or the effects stay in the outbox. On shelf, give `serveShelf(relay:)` or
      `serveShelf(jobs: true)` with the job `cadence.outbox_relay`. See [effects](../tutorial/step-07.md#effects).
- [ ] Run one relay for each database, or more relays with a lease. A relay that stops holds its entries until
      the lease ends (2 minutes by default).
- [ ] Look at the dead letters. An effect goes to the dead letters after 10 attempts (with a backoff from 30
      seconds to 1 hour). A job goes there when it has no attempts left, or when its issue is not retryable. See
      [jobs](../guides/jobs.md#what-happens-after-an-attempt).
- [ ] Know the commands: `cadence outbox --env prod --failed` lists the dead effects, and
      `cadence job retry <jobId> --env prod` runs a dead job again.

## Logs, metrics and traces

- [ ] Send the logs as JSON lines to the standard output, or to a file in a directory that the operator chooses.
      See [logs](logs.md).
- [ ] Keep `Redaction.standard()`, and add each header and query parameter of the app that has a secret. See
      [redaction](logs.md#redaction).
- [ ] Give a metric export, for example `EmfMetricExport` on AWS. See [exports](metrics-and-health.md#exports).
- [ ] Give a `TracePolicy` with a store, and keep each `5xx`. See [traces](traces.md).
- [ ] Give the keys of the debug header to the support team only, and change them as you change other secrets.
      A signed value is correct for 15 minutes or less. See [the debug header](traces.md#the-debug-header).
- [ ] If you use a collector, call `flush` on the span export after each Lambda invocation and before the server
      stops. See [OpenTelemetry](opentelemetry.md#limits).

## Alerts

Make an alert on each of these signals:

| Signal | Metric or source | Why |
|---|---|---|
| Failures of the server | `http.server.request.duration` with a `status` of 500 or more | A bug or a system that is down |
| The safety net | `cadence.issues` with the code `cadence.unexpected` | A handler or a store threw |
| Slow requests | The p99 of `http.server.request.duration` for each route | A slow store or upstream |
| Refused requests | `cadence.rate_limited` | A client in a loop, or a limit that is too low |
| Failed eager deliveries | `cadence.effects` with `outcome=failed` | An eager effect did not go out. The relay does not record this metric |
| Dead effects and jobs | `cadence outbox --env prod --failed`, or a `HealthCheck.threshold` with a count of your app | Effects or jobs that need a person |
| An unhealthy instance | `GET /_admin/health` gives `503` | The load balancer stops traffic to the instance |
| Undeclared issues | `cadence.issues.undeclared` | An endpoint gives an issue that its contract does not name |
| Contract violations | `cadence.contract_violations` | A response does not agree with its contract |

## Development tools

- [ ] Do not serve `/_cadence` in production. A production app never serves it: it writes traces to a store, and
      you read them with `cadence explorer --env prod`. See [the explorer](traces.md#the-explorer).
- [ ] Do not trust `X-Request-Id` from the client unless a proxy that you control sets it.
- [ ] Before you take a new version of cadence, read [upgrades between versions](../migration/upgrades.md).
