# Outbound calls, circuit breakers and bulkheads

Call another service from a handler with the HTTP client of the app: send the trace, stop before the deadline,
turn the status of the answer into an issue, and stop the calls to a service that fails.

## When to use it

| You want | Use |
|---|---|
| The call in the trace, the span export and the metrics | `ctx.outbound(service, call, method:, route:)` |
| A status that is not `2xx` to fail the call | `status:` and `accept:` of `ctx.outbound`, or `UpstreamAnswer.check` |
| No call to a service that fails now, and an answer at once | A `CircuitBreaker` for the service, in `breaker:` |
| A limit of the calls to a slow service at the same time | A `Bulkhead` for the service, in `bulkhead:` |

cadence gives no HTTP client. The call gets the headers of its span as a plain `Map<String, String>`, so
`package:http`, the `HttpClient` of `dart:io` and treble all work. The
[OpenTelemetry page](../operations/opentelemetry.md#outbound-calls) tells what the trace, the spans and the metrics
record.

## Make a call

The context gives what any client needs:

| Member | What it gives |
|---|---|
| `ctx.outbound(service, call, method:, route:)` | Runs the call in a new client span, and records it |
| `ctx.trace` | The `SpanContext` of the server span: `traceId`, `spanId` and the `tracestate` of the caller |
| `ctx.outboundHeaders()` | `traceparent` with a new child span, and `tracestate`. With `requestId: true`, also `x-request-id` |
| `ctx.timeLeft()` | The time to the deadline less a margin of 250 milliseconds, or `null` with no deadline. Never less than zero |

`ctx.outbound` gives the call the headers of its client span. Give the method and the route template of the call,
never its path, and a function that reads the status of the answer:

<!-- sample: ../samples/lib/operations/outbound_calls.dart#outbound -->
```dart
/// Reads a note from the archive service, with the `HttpClient` of `dart:io`.
///
/// The call sends the trace of the request, and it stops 250 milliseconds before the deadline of the request. The
/// trace, the spans and the metrics record the call.
final class GetArchivedNoteHandler extends ActionHandler<String> {
  /// Makes the handler.
  const GetArchivedNoteHandler(this.archive, this.client);

  /// The URL of the archive service.
  final Uri archive;

  /// The HTTP client of the app.
  final HttpClient client;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    final timeout = ctx.timeLeft() ?? const Duration(seconds: 10);
    final result = await ctx.outbound(
      'archive',
      method: HttpMethod.get,
      route: '/notes/{noteId}',
      status: (answer) => answer.status,
      requestId: true,
      (headers) async {
        final request = await client.getUrl(archive.resolve('/notes/$incoming')).timeout(timeout);
        headers.forEach(request.headers.set);
        final response = await request.close().timeout(timeout);
        final text = await utf8.decodeStream(response).timeout(timeout);
        return (status: response.statusCode, retryAfter: response.headers.value('retry-after'), text: text);
      },
    );
    // A 2xx passes. A 429 or a 503 gives `UpstreamUnavailable`, and another status gives `UpstreamFailed`.
    final checked = result.andThen(
      (answer) => UpstreamAnswer.check('archive', answer.status, retryAfter: answer.retryAfter).map((_) => answer.text),
    );
    return switch (checked) {
      Pass(value: final text) => Reply.ok(Note.contract.of(Note(text))),
      Fail(:final issues) => Reply.reject(issues),
    };
  }
}
```

The result is the answer of the call for each status. `ctx.outbound` never throws. A `TimeoutException` gives
`Fail` with `UpstreamTimedOut`, another exception gives `UpstreamFailed`, and an `Error` gives `Unexpected`.

A `4xx` is a decision of the app: put each `4xx` that the handler handles, for example `404`, in `accept`.

### Calls outside `ctx.outbound`

Without `ctx.outbound`, send `ctx.outboundHeaders()` with the call: the trace goes on, but cadence records no span.
An effect handler has `trace`, `outboundHeaders()` and `timeLeft()` on its `EffectContext`, and a job on its
`JobContext`, with the span of the delivery or the attempt. After the response of a request, an effect handler has
the server span of the request. A job uses its `jobId` as the `x-request-id`. In a test, give `timeLeft` a
`MkClock`: `ctx.timeLeft(clock: clock)`.

## Add a breaker and a bulkhead

Make one breaker and one bulkhead for each service, for the life of the process, for example in the root. A breaker
does no I/O, and it keeps its state in the process:

<!-- sample: ../samples/lib/guides/outbound_calls.dart#setup -->
```dart
/// The archive service: its client, its breaker and its bulkhead. Make one for the process, in the root.
final class Archive {
  /// Makes the archive service with the [client] of the app.
  Archive(this.url, this.client, {Clock clock = const Clock.system()})
    : breaker = CircuitBreaker('archive', minimumCalls: 5, openFor: const Duration(seconds: 20), clock: clock);

  /// The URL of the archive service.
  final Uri url;

  /// The HTTP client of the app.
  final ArchiveClient client;

  /// Opens after 5 calls in 30 seconds, if half of them fail.
  final CircuitBreaker breaker;

  /// Lets 20 calls run at the same time.
  final Bulkhead bulkhead = Bulkhead('archive', maxConcurrent: 20);

  /// Adds the gauges of the breaker and the bulkhead to the [registry], and gives the health check of the breaker.
  HealthCheck observe(MetricRegistry registry) {
    breaker.registerIn(registry);
    bulkhead.registerIn(registry);
    return HealthCheck.breaker(breaker);
  }
}
```

Give them to `ctx.outbound`. The bulkhead runs first, then the breaker, then the call and the status check:

<!-- sample: ../samples/lib/guides/outbound_calls.dart#handler -->
```dart
/// Reads a note from the archive service, through its breaker and its bulkhead.
final class GetArchivedHandler extends ActionHandler<String> {
  /// Makes the handler.
  const GetArchivedHandler(this.archive);

  /// The archive service.
  final Archive archive;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    final result = await ctx.outbound(
      'archive',
      method: HttpMethod.get,
      route: '/notes/{noteId}',
      status: (answer) => answer.status,
      // A 404 passes to the handler. Each other status that is not 2xx fails, and the breaker counts it.
      accept: {404},
      retryAfter: (answer) => answer.retryAfter,
      breaker: archive.breaker,
      bulkhead: archive.bulkhead,
      (headers) => archive.client(archive.url.resolve('/notes/$incoming'), headers),
    );
    return switch (result) {
      Pass(value: (status: 404, retryAfter: _, body: _)) => Reply.fail(NotFound('note', id: incoming)),
      Pass(value: (status: _, retryAfter: _, :final body)) => Reply.ok(Note.contract.of(Note(body))),
      Fail(:final issues) => Reply.reject(issues),
    };
  }
}
```

## Options

| `CircuitBreaker` option | Default | What it does |
|---|---|---|
| `failureRate` | `0.5` | The part of failed calls in the window that opens the breaker |
| `window` | 30 seconds | The time of the results that the breaker counts |
| `minimumCalls` | 10 | The calls in the window before the breaker can open |
| `openFor` | 30 seconds | The time that the breaker stays open |
| `halfOpenCalls` | 1 | The trial calls of a half-open breaker. Each must pass to close it |
| `clock` | `Clock.system()` | The current time. Give a `MkClock` in tests |

| State | What `run` does | Next state |
|---|---|---|
| Closed | Runs each call, and counts its result | Open, at the failure rate |
| Open | Refuses each call at once, with the time left open | Half open, after `openFor` |
| Half open | Runs `halfOpenCalls` trial calls, and refuses the others | Closed if each trial passes, open if one fails |

A failed call is a `Fail` with `UpstreamFailed`, `UpstreamTimedOut`, `UpstreamUnavailable`, `DeadlineExceeded` or
`Unexpected`. Another `Fail`, and a status in `accept`, count as a pass: the service gave an answer.

`Bulkhead(name, maxConcurrent:)` refuses a call at once when `maxConcurrent` calls are in progress. It does not wait.

| `ctx.outbound` option | What it does |
|---|---|
| `status` | Reads the status of the answer, for the trace, the span and the metric |
| `accept` | With `status`, checks the status with `upstreamIssueOf`. A `2xx` or a status in the set passes |
| `retryAfter` | Reads the `Retry-After` header of the answer, for `UpstreamUnavailable` |
| `breaker`, `bulkhead` | Can refuse the call before it runs |
| `requestId` | Also sends `x-request-id` |

## Issues and statuses

`UpstreamAnswer.check(service, status, retryAfter:, accept:)` gives the issue of a status, for any client.
`upstreamIssueOf` gives the same issue kind, or `null`, and `retryAfterOf` reads a `Retry-After` header, in seconds or
as an HTTP date. `ctx.outbound` does the same check with `status:` and `accept:`.

| Issue kind | Status | When |
|---|---|---|
| `UpstreamUnavailable` | 503, with `Retry-After` if the wait is known | The service gave `429` or `503`, the breaker is open (the wait is the time left open), or the bulkhead is full |
| `UpstreamFailed` | 502 | The service gave another status that is not in `accept`, or the call threw an exception |
| `UpstreamTimedOut` | 504 | The call threw a `TimeoutException` |
| `Unexpected` | 500 | The call threw an `Error` |

The relay of the outbox and the job runner try again after `UpstreamUnavailable`, `UpstreamFailed` and
`UpstreamTimedOut`.

## Observe the breakers

`registerIn(registry)` adds a gauge to a `MetricRegistry`: `cadence.breaker.state{name=<name>}` is 0 when closed, 1
when half open and 2 when open, and `cadence.bulkhead.active{name=<name>}` is the number of calls in progress.
`HealthCheck.breaker(breaker)` gives the check `breaker.<name>` with the state as its message. It stays healthy when
the breaker is open: the fault is in the other service, and an unhealthy check would make a load balancer stop the
traffic to each instance. See [metrics and health](../operations/metrics-and-health.md).

## Tests

Give the breaker a `MkClock`, and give the app a client that answers from a list:

<!-- sample: ../samples/test/outbound_calls_test.dart#test -->
```dart
late MkClock clock;
late List<ArchiveAnswer> answers;
late Archive archive;
late MkApp<Archive> app;

setUp(() {
  clock = MkClock(DateTime.utc(2026, 12, 13, 10));
  answers = [];
  // The client of the test gives the next answer of the list.
  archive = Archive(Uri.parse('http://archive.test'), (url, headers) async => answers.removeAt(0), clock: clock);
  app = MkApp(
    routes: [Route.of(getArchived, (archive) => GetArchivedHandler(archive))],
    deps: archive,
    work: const UnitOfWork.none(reason: 'the archive is another service'),
  );
});

test('a 404 of the archive is a 404 of the app, and a 503 gives 503 with Retry-After', () async {
  answers.addAll([
    (status: 404, retryAfter: null, body: ''),
    (status: 503, retryAfter: '5', body: ''),
  ]);
  expect(await app.send(MkRequest.get('/archive/nte_1')), hasIssue(code: 'cadence.not_found'));
  final unavailable = await app.send(MkRequest.get('/archive/nte_1'));
  expect(unavailable.status, 503);
  expect(unavailable.headers['retry-after'], '5');
});

test('after 5 failed calls the breaker opens, and the app answers 503 with no call', () async {
  answers.addAll([for (var i = 0; i < 5; i++) (status: 500, retryAfter: null, body: '')]);
  for (var i = 0; i < 5; i++) {
    expect((await app.send(MkRequest.get('/archive/nte_1'))).status, 502);
  }
  expect(archive.breaker.state, BreakerState.open);
  clock.advance(const Duration(seconds: 15));
  final refused = await app.send(MkRequest.get('/archive/nte_1'));
  expect(refused.status, 503);
  expect(refused.headers['retry-after'], '5');

  clock.advance(const Duration(seconds: 5));
  answers.add((status: 200, retryAfter: null, body: 'Buy milk'));
  expect((await app.send(MkRequest.get('/archive/nte_1'))).status, 200);
  expect(archive.breaker.state, BreakerState.closed);
});
```

## Limits

- A breaker and a bulkhead keep their state in the process. Each instance of the app opens its own breaker.
- Only a request handler has `ctx.outbound`. An effect handler or a job can call `breaker.run` and
  `bulkhead.run`, but its calls make no client span and no metric.
- A call that the breaker or the bulkhead refuses is still an `OutboundCall` step, with a client span and a metric
  with the status `error`.
- There are no retries inside a handler. The client of the app, or a job, decides to try again.
