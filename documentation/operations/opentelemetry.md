# OpenTelemetry

Send a span for each request, each effect delivery and each job attempt to an OpenTelemetry collector, so the
requests of cadence show in the same traces as the other services. This page describes cadence 0.1, a pre-release.

## When to use it

| You want | Use |
|---|---|
| The spans in a collector, for example Jaeger, Grafana Tempo or Honeycomb | `OtlpSpanExport` from `cadence_otel` |
| The spans in the log, with no collector | `SpanExport.stdout()` from `cadence` |
| Why one request got its status | The [trace explorer](traces.md). A span has the codes of the issues, but not the path |
| The trace to go on to the services that a handler calls | `ctx.outbound(...)`, or `ctx.outboundHeaders()`, with any HTTP client |

## Setup

Add the package:

```sh
dart pub add cadence_otel
```

Give the export to `Observability(spans:)`. The operator names the collector with the standard variable
`OTEL_EXPORTER_OTLP_ENDPOINT`:

<!-- sample: ../samples/lib/operations/otel.dart#export -->
```dart
/// Sends the spans to the collector that the operator names, over OTLP/HTTP with JSON.
///
/// The [send] function replaces the HTTP client, for a test.
OtlpSpanExport spanExportOf(Map<String, String> environment, {OtlpSend? send}) => OtlpSpanExport(
  Uri.parse(environment['OTEL_EXPORTER_OTLP_ENDPOINT'] ?? 'http://localhost:4318'),
  serviceName: 'notes',
  resource: {'deployment.environment': environment['NOTES_ENVIRONMENT'] ?? 'local'},
  send: send,
);

/// The observability of the server: the spans go to the collector.
Observability observabilityWithSpans(OtlpSpanExport spans) => Observability(spans: spans);
```

The export sends OTLP/HTTP with JSON to `<endpoint>/v1/traces`, with `HttpClient` from `dart:io`. It needs no
OpenTelemetry SDK.

## Options

| Option | Default | What it does |
|---|---|---|
| `headers` | None | The headers of each request, for example the API key of a hosted collector |
| `serviceName` | `cadence` | The resource attribute `service.name` |
| `resource` | None | More resource attributes, for example `deployment.environment` |
| `batch` | 64 | The number of spans in one request. The export sends when the queue has this number |
| `maxQueue` | 2048 | The maximum number of spans in the queue. The export drops the next span, and counts it in `dropped` |
| `timeout` | 10 seconds | The maximum time of one request to the collector |
| `send` | `HttpClient` | A function that sends one request, for a test |

The export never throws, and a span never stops a request. If the collector does not give a `2xx` status, the
export drops the batch. `SpanExport.composite([...])` sends each span to more than one export.

## The spans

| Span | Kind | When |
|---|---|---|
| `GET /notes/:noteId` | Server | Each request. Its name has the route template, never the raw path |
| `cadence.phase <PHASE>`, for example `cadence.phase SYSTEM` | Internal | Each phase of the diagram that ran. Each node visit is an event of its phase, with its answer |
| `cadence.effect.deliver <Effect>` | Producer | Each delivery of an effect, with a link to the span of the request |
| `cadence.job <name>` | Consumer | Each attempt of a job, with a link to the span that put the job in the queue |
| `GET /rates/{currency}` | Client | Each call of a handler with `ctx.outbound`. Its name has the route template of the call |

A delivery and a job have a link to the request, not a parent: they can run minutes later, in another process.
The outbox and the job store keep the `traceparent` of the request for this.

The server span has the attributes of the HTTP conventions of OpenTelemetry (`http.request.method`,
`http.route`, `http.response.status_code`) and these attributes of cadence. A method that the app does not know is
`_OTHER` in the name and in `http.request.method`, as the conventions say:

| Attribute | Example |
|---|---|
| `cadence.request_id` | `req_1` |
| `cadence.endpoint`, `cadence.api_version`, `cadence.version_source` | `GetNote`, `1`, `header` |
| `cadence.terminal_node` | `is_forbidden` |
| `cadence.issue_codes` | `["notes.note_locked"]`: the codes only, never a message or a value |
| `cadence.settle` | `commit`, `rollback` or `none` |
| `cadence.idempotency` | The idempotency outcome, if the request had a key |

A status of `500` or more marks the server span as an error.

## Propagation

A request with a W3C `traceparent` header joins the trace of the caller: the server span has the trace id of the
header, and the span of the caller is its parent. With no correct header, the trace id comes from the adapter (the
X-Ray id on AWS Lambda), or the app makes a new one. The engine keeps the `tracestate` header of the caller with a
correct `traceparent`, if it has 512 characters or fewer.

### Outbound calls

The app brings its own HTTP client. The context gives what any client needs to send the trace on:

| Member | What it gives |
|---|---|
| `ctx.outbound(service, call, method:, route:)` | Runs the call in a new client span, and records it. See below |
| `ctx.trace` | The `SpanContext` of the server span: `traceId`, `spanId` and the `tracestate` of the caller |
| `ctx.outboundHeaders()` | `traceparent` with a new child span, and `tracestate`. With `requestId: true`, also `x-request-id` |
| `ctx.timeLeft()` | The time to the deadline less a margin of 250 milliseconds, or `null` with no deadline. Never less than zero |

`ctx.outbound` gives the call the headers of its client span, as a plain `Map<String, String>`. Give the method and
the route template of the call, never its path, and a function that reads the status of the answer:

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

Each call gives:

- an `OutboundCall` step in the [trace](traces.md), with the service, the method, the route, the status and the
  time;
- a client span, the child of the server span, with `http.request.method`, `url.template`, `peer.service` and
  `http.response.status_code`. A status of `400` or more, or a failed call, marks it as an error;
- the metric `http.client.request.duration`, with the dimensions `service`, `method` and `status` (the class of
  the status, or `timeout`, `error` or `none`).

The result is the answer of the call for each status. `ctx.outbound` never throws. A `TimeoutException` gives
`Fail` with `UpstreamTimedOut`, another exception gives `UpstreamFailed`, and an `Error` gives `Unexpected`.

### The issue of an upstream answer

`UpstreamAnswer.check(service, status, retryAfter:, accept:)` gives the issue of a status, for any client.
`upstreamIssueOf` gives the same issue kind, or `null`, and `retryAfterOf` reads a `Retry-After` header:

| Status of the answer | Result | Response of the request |
|---|---|---|
| `2xx`, or a status in `accept` | `Pass` with the status | The decision of the handler |
| `429`, `503` | `UpstreamUnavailable`, with the wait of `Retry-After` (seconds or an HTTP date) | `503`, with `Retry-After` |
| Another status | `UpstreamFailed` with the status | `502` |

`ctx.outbound` takes the same check with `status:` and `accept:`, and a `CircuitBreaker` and a `Bulkhead`: see
[outbound calls](../guides/outbound-calls.md). A `4xx` is a decision of the app: put each `4xx` that the handler handles, for example `404`, in `accept`. The
relay of the outbox and the job runner try again after `UpstreamUnavailable`, as after `UpstreamFailed`.

Without `ctx.outbound`, send `ctx.outboundHeaders()` with the call: the trace goes on, but cadence records no span.
An effect handler has `trace`, `outboundHeaders()` and `timeLeft()` on its `EffectContext`, and a job on its
`JobContext`, with the span of the delivery or the attempt. After the response of a request, an effect handler has
the server span of the request. A job uses its `jobId` as the `x-request-id`. In a test, give `timeLeft` a
`MkClock`: `ctx.timeLeft(clock: clock)`.

## Tests

Give `send` a function that keeps each request, and call `flush` before you read the spans:

<!-- sample: ../samples/test/operations_otel_test.dart#test -->
```dart
late List<Map<String, Object?>> spans;
late MkApp<NotesDeps> app;
late OtlpSpanExport export;

/// A collector in the test: it keeps the spans of each request to `/v1/traces`.
Future<int> collect(Uri _, Map<String, String> _, List<int> body) async {
  final data = jsonDecode(utf8.decode(body)) as Map<String, Object?>;
  for (final resource in data['resourceSpans']! as List) {
    for (final scope in (resource as Map)['scopeSpans']! as List) {
      spans.addAll([for (final span in (scope as Map)['spans']! as List) span as Map<String, Object?>]);
    }
  }
  return 200;
}

setUp(() {
  spans = [];
  export = spanExportOf({}, send: collect);
  app = MkApp(
    routes: [Route.of(getNote, (deps) => GetNoteHandler(deps.notes))],
    dependencies: (notes: NoteStore({'nte_1': const Note('Buy milk')})),
    work: const UnitOfWork.none(reason: 'the notes are in memory'),
    observability: observabilityWithSpans(export),
  );
});

test('one server span named after the route, and one span for each phase', () async {
  await app.send(MkRequest.get('/notes/nte_1'));
  await export.flush();
  final server = spans.firstWhere((span) => span['kind'] == 2);
  expect(server['name'], 'GET /notes/:noteId');
  expect(spans.map((span) => span['name']), contains('cadence.phase SYSTEM'));
});

test('a traceparent header puts the request in the trace of the caller', () async {
  const caller = '00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01';
  await app.send(MkRequest.get('/notes/nte_1').header('traceparent', caller));
  await export.flush();
  final server = spans.firstWhere((span) => span['kind'] == 2);
  expect(server['traceId'], '4bf92f3577b34da6a3ce929d0e0e4736');
  expect(server['parentSpanId'], '00f067aa0ba902b7');
});
```

There is no `isSpan` matcher yet, and `MkTelemetry` does not keep spans. Read the spans as JSON, as above.

## Limits

- The export sends when the queue has `batch` spans, or when you call `flush`. It has no timer, and the adapters do
  not call `flush`. Call `flush` after each invocation on AWS Lambda, and before the server stops.
- There are no `cadence.handler` or `cadence.work` spans, and no `url.scheme`, `server.address` or `enduser.id`
  attributes.
- Only a request handler has `ctx.outbound`. An effect handler or a job can send `outboundHeaders()`, but its calls
  make no client span. The bridge to treble does not send `traceparent`: give `ctx.outboundHeaders()` to the call.
- There is no OTLP export of metrics or logs. Use the [metric exports](metrics-and-health.md#exports) and the
  [log outputs](logs.md).

