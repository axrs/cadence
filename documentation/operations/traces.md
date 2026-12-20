# Traces, sampling and the explorer

See why a request got its status: the path through the decision diagram, the issues, the unit of work and the
effects. Keep the traces that matter in production, and read them in the explorer on your own machine.

## When to use it

| You want | Use |
|---|---|
| To see each request while you develop | `cadence dev` and its explorer at `/_cadence` |
| To keep some traces in production | `Observability(traces: TracePolicy(store:, keep:))` |
| The trace of one request of one customer | A signed `cadence-debug` header |
| To know what a request would do, with no change | A dry run: `cadence explain` or `App.explain` |
| To read the traces of an environment | `cadence trace <requestId> --env <name>` or `cadence explorer --env <name>` |

## Setup

Sampling happens at the end of the request, when the status is known. The first rule whose condition is true
decides, and the app keeps the trace with the rate of that rule:

<!-- sample: ../samples/lib/operations/traces.dart#policy -->
```dart
/// Keeps each failure of the server, each request of a support engineer, each slow request, a tenth of the client
/// errors, and nothing else.
TracePolicy tracePolicyOf(TraceStore store, {required List<String> debugKeys, Clock clock = const Clock.system()}) =>
    TracePolicy(
      store: store,
      keep: TraceSampling.rules([
        KeepWhen.status(atLeast: 500),
        KeepWhen.terminalNode('safety_net'),
        KeepWhen.debugHeader(keys: debugKeys, clock: clock),
        KeepWhen.slowerThan(const Duration(seconds: 2)),
        KeepWhen.status(atLeast: 400, rate: 0.1),
      ]),
    );
```

A server with no cloud store keeps its traces in files, in a directory that the operator chooses:

<!-- sample: ../samples/lib/operations/traces.dart#server -->
```dart
/// The traces of a server with no cloud store: files in the directory that the operator chooses. The store keeps
/// the latest 10 000 traces.
TracePolicy serverTraces(Map<String, String> environment) => tracePolicyOf(
  FileTraceStore(environment['NOTES_TRACE_DIR'] ?? '.cadence/traces'),
  debugKeys: [?environment['NOTES_DEBUG_KEY']],
);
```

`TraceSampling.standard()` keeps each `5xx`, each safety net, each request slower than 2 seconds, 10 % of the
`4xx` and 1 % of the rest. `TraceSampling.all()` keeps each trace, for development and tests.

The summary line goes to the log for each request, also when the app does not keep the trace. Thus the log tells
what happened, and a kept trace tells why.

## Stores

| Store | Package | Notes |
|---|---|---|
| `RingBufferTraceStore` | `cadence` | The last 1000 traces in memory, for `cadence dev` and tests |
| `FileTraceStore` | `cadence_io` | JSON files in a directory, the latest 10 000 by default |
| `S3TraceStore` | `cadence_aws` | JSON objects in a bucket, the newest first in a key listing |

Each store keeps the trace after the redaction pass, so a stored trace has no secrets.

## The debug header

`KeepWhen.debugHeader(keys:)` keeps the trace of a request with a `cadence-debug` header that one of the keys
signed. A value is correct for 15 minutes or less. Make it with `DebugHeader.sign(key)`, for example in a tool of
the support team. The app never trusts a header that is not signed, and the redaction removes the header from each
trace and log. The rule ignores a key with fewer than 16 bytes, so an empty variable of the environment signs
nothing.

> **Warning:** A debug value signs only its expiry time. It is not bound to a customer, a path or a method. A
> person with a copy can make the app keep the traces of their own requests until it expires. They cannot read the
> traces with it. Give a value to one person, with a short `lifetime`, for example
> `DebugHeader.sign(key, lifetime: const Duration(minutes: 5))`. If a value leaks, change the key.

If the app has a namespace, give it to the rule: with `KeepWhen.debugHeader(keys: keys, namespace: 'shop')`, the
header is `shop-debug`. The redaction removes the debug header of each namespace.

## The explorer

| Path | Shows |
|---|---|
| `/_cadence` | The list of the requests: time, method, route, status, duration and the last node |
| `/_cadence/traces/{requestId}` | One trace: the path through the diagram, the issues on the body, the request and the response, the unit of work and the effects, and a timeline |
| `/_cadence/routes` | Each route with its version, authentication, idempotency, rate limits and unit of work |
| `/_cadence/contracts` | Each contract, expanded |
| `/_cadence/explain` | A dry run |
| `/_cadence/jobs`, `/_cadence/outbox` | The jobs, the schedules, the dead letters, and the entries of the outbox |

Each call of a handler with [`ctx.outbound`](opentelemetry.md#outbound-calls) is an `OutboundCall` step: the
service, the method, the route template, the status and the time. The timeline shows the time of the call, and
`cadence trace` lists the call under the settlement.

A production app never serves `/_cadence`. It writes its traces to a store, and you run the explorer on your
machine: `cadence explorer --env prod`.

The explorer needs no credential, but it accepts only a request from your machine. A request whose `Host` is not
`localhost`, `127.0.0.1` or `[::1]`, whose `Origin` is another site, or that has `Sec-Fetch-Site: cross-site` gets
`403`. Thus a page of another site that you open cannot read the traces or run a job, also with DNS rebinding. A
request from a client address that is not loopback also gets `403`, so another machine on the network cannot use the
explorer. In a container, the explorer thus refuses the browser of the host machine: run `cadence dev` on the host.

If the app has a namespace (`App.build(namespace: 'notes')`), each path starts with `/_<namespace>` in place of
`/_cadence`, for example `/_notes/routes`. Run `cadence trace` and `cadence explain` in the folder of the service:
they read the namespace that the last build of the app recorded there. See
[the key `namespace`](../reference/cadence-yaml.md).

While `cadence dev` runs, two commands use the explorer from a second terminal:

| Command | What it does |
|---|---|
| `cadence trace <requestId>` | Writes the trace as text |
| `cadence explain POST /notes --body body.json` | Sends a dry run and writes its trace. The exit code is 1 if a step stops the request before the handler. Give `--token` for the caller |

Both use `http://localhost:8080`. Set `PORT` or give `--url` for another address.

## A dry run

A dry run runs each node before the handler, then rolls the unit of work back and discards the effects. It tells
which route matches, whether a token passes, which issues a body gives, and whether a rate limit stops the request.
It stops before the idempotency node, because a claim of a key writes to the store:

<!-- sample: ../samples/test/operations_traces_test.dart#explain -->
```dart
test('a dry run stops before the handler, and changes nothing', () async {
  final handled = await app.app.explain(MkRequest.get('/notes/nte_9').toRaw().valueOrNull!);
  expect(handled.response.status, 204);
  expect(handled.trace.terminalNode, Node.handle);
});
```

## Tests

Give the app a `RingBufferTraceStore`, and read it after each request:

<!-- sample: ../samples/test/operations_traces_test.dart#test -->
```dart
const debugKey = 'a-debug-key-of-32-characters-or-more';
late RingBufferTraceStore store;
late MkApp<NotesDeps> app;

setUp(() {
  store = RingBufferTraceStore();
  app = MkApp(
    routes: [Route.of(getNote, (deps) => GetNoteHandler(deps.notes))],
    deps: (notes: NoteStore({'nte_1': const Note('Buy milk')})),
    work: const UnitOfWork.none(reason: 'the notes are in memory'),
    observability: Observability(traces: tracePolicyOf(store, debugKeys: [debugKey])),
  );
});

Future<List<String>> kept() async => [for (final trace in (await store.recent()).valueOrNull!) trace.requestId];

test('a 200 with no debug header is not kept', () async {
  await app.send(MkRequest.get('/notes/nte_1'));
  expect(await kept(), isEmpty);
});

test('a signed debug header keeps the trace of that one request', () async {
  final header = DebugHeader.sign(debugKey);
  await app.send(MkRequest.get('/notes/nte_1').header(DebugHeader.name, header));
  expect(await kept(), ['req_1']);
  final trace = (await store.find('req_1')).valueOrNull!;
  expect(trace.status, 200);
});

test('a header with no correct signature is not trusted', () async {
  await app.send(MkRequest.get('/notes/nte_1').header(DebugHeader.name, 'forged'));
  expect(await kept(), isEmpty);
});
```

In a test, `res.trace` is the trace of each `MkResponse`, and a matcher that fails prints the summary of the trace.

## Limits

- The explorer of a deployed environment reads the store of the environment. It does not show the requests that
  the rules did not keep.
- A dry run does not run the handler, so it does not know the answer of a `ResourceHandler` lookup.
