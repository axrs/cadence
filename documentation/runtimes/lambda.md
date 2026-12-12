# Running on AWS Lambda

Run the same app on AWS Lambda with the custom runtime `provided.al2023`: a native program that asks the Runtime
API for each event, changes it into a request, and sends the response back. This page describes cadence 0.1, a
pre-release.

## When to use it

| You want | Use |
|---|---|
| No server to run, and a cost for each request | `cadence_lambda` behind API Gateway, a Function URL or a load balancer |
| Jobs from a queue or a schedule on Lambda | `LambdaRuntime.serveJobs`. See [jobs](../guides/jobs.md) |
| A process that runs all the time | [shelf](shelf.md) or [a container](containers.md) |

## Setup

`cadence create --runtime lambda` makes a project with `bin/bootstrap.dart`. Its `main` makes the runtime from
`AWS_LAMBDA_RUNTIME_API`, and serves:

<!-- sample: ../samples/lib/runtimes/lambda.dart#bootstrap -->
```dart
/// Serves the notes on Lambda. `bin/bootstrap.dart` calls it with `LambdaRuntime.fromEnvironment()`.
///
/// The runtime calls `init` one time for each execution environment, and keeps the app while the environment is
/// warm. One function serves each route: API Gateway gives the route key, and the app uses it.
Future<Checked<void>> serveNotes(LambdaRuntime runtime) => runtime.serve(
  init: () async => buildNotesApp((notes: NoteStore({'nte_1': const Note('Buy milk')}))),
  dispatch: Dispatch.byRouteKeyOrPath(),
);
```

The variable `CADENCE_SERVE` of the template chooses the loop: `http` (the default) for the HTTP events, or `jobs`
for SQS and EventBridge Scheduler. To build and deploy, see [deploying to AWS Lambda](lambda-deploy.md).

## The loop

1. The runtime calls `init` one time for each execution environment. `init` makes the root dependencies and the
   app. If it gives a `Fail`, the runtime sends each issue to `/runtime/init/error`, and Lambda stops the
   environment.
2. For each invocation, the runtime asks `/invocation/next` for the event.
3. The first format that knows the event changes it into a `RawRequest`. The deadline of the invocation becomes
   the deadline of the request.
4. The app handles the request, and the format changes the response into the response of the event.
5. The runtime sends the response to `/invocation/{id}/response`.
6. The runtime runs the work after the response, for example the effects after the commit. It stops 250
   milliseconds before the deadline, and the outbox relay delivers the rest.

An HTTP failure is a response: a `404` or a `500` goes to API Gateway as a response. Only an event that the runtime
cannot decode goes to `/invocation/{id}/error`.

## Events

| Integration | Format | Notes |
|---|---|---|
| API Gateway HTTP API, payload 2.0 | `ApiGatewayV2Format` | Joins repeated headers with commas, and puts cookies in `cookies` |
| Function URL | `ApiGatewayV2Format` | The same payload as API Gateway 2.0 |
| API Gateway REST API, payload 1.0 | `ApiGatewayV1Format` | Merges `multiValueHeaders`. Add `binaryMediaTypes` for CBOR |
| Application Load Balancer | `AlbFormat` | Single-value or multi-value headers, as the target group sends them |

`EventFormats.auto()` knows each of them, and is the default. A body that is not text, for example CBOR, goes as
base64 with `isBase64Encoded: true`.

The address of the client comes from `requestContext`, which API Gateway sets and a client cannot change. The
request counts as HTTPS. A JWT authorizer of API Gateway gives its claims to `GatewayClaimsAuthenticator`, which
the app can use only on Lambda.

## Layouts

Each layout runs the same app. Only the dispatch and the infrastructure change:

| Layout | Dispatch | When |
|---|---|---|
| One function for all routes | `Dispatch.byRouteKeyOrPath()` | Fewer cold starts, and one unit to deploy |
| One function for each group of routes | `Dispatch.byRouteKeyOrPath()` | Different memory, timeouts or permissions for each group |
| One function for each route | `Dispatch.byEnv('CADENCE_ROUTE')` or `Dispatch.byName(header)` | Least privilege for each route |

With `byRouteKeyOrPath`, a route key from API Gateway, for example `GET /notes/{noteId}`, chooses the route, so the
app does not match the path again. With no route key, for example `$default` or a load balancer, the app matches
the method and the path.

With one function for each route, the infrastructure gives each function the name of its endpoint:

<!-- sample: ../samples/lib/runtimes/lambda.dart#one-route -->
```dart
/// Serves one route in each function. The infrastructure gives each function `CADENCE_ROUTE`, for example
/// `GetNote`.
Future<Checked<void>> serveOneRoute(LambdaRuntime runtime, Map<String, String> environment) => runtime.serve(
  init: () async => buildNotesApp((notes: NoteStore({'nte_1': const Note('Buy milk')}))),
  dispatch: Dispatch.byEnv('CADENCE_ROUTE', environment: environment),
);
```

If `CADENCE_ROUTE` names no route of the app, the runtime reports it at `init`, before the first event.

## Tests

`MkRuntimeApi` from `cadence_lambda_test` plays the Runtime API, and `MkEvents` makes the event of each integration from
an `MkRequest`:

<!-- sample: ../samples/test/runtimes_lambda_test.dart#test -->
```dart
test('each event format goes through the loop to the same app', () async {
  final api = MkRuntimeApi()
    ..enqueue(await MkEvents.apiGatewayV2(MkRequest.get('/notes/nte_1'), routeKey: 'GET /notes/{noteId}'))
    ..enqueue(await MkEvents.apiGatewayV1(MkRequest.get('/notes/nte_1')))
    ..enqueue(await MkEvents.alb(MkRequest.get('/notes/nte_9')));
  await serveNotes(LambdaRuntime(api));

  expect(api.takeResponse(), isPass(containsPair('statusCode', 200)));
  expect(api.takeResponse(), isPass(containsPair('statusCode', 200)));
  expect(api.takeResponse(), isPass(containsPair('statusCode', 404)), reason: 'a 404 is a response, not an error');
});

test('an event that no format knows goes to the error path of the invocation', () async {
  final api = MkRuntimeApi()..enqueue({'source': 'aws.events'});
  await serveNotes(LambdaRuntime(api));
  expect(api.log, contains('POST /invocation/request-1/error'));
});

test('a function for one route reports an unknown route at init', () async {
  final api = MkRuntimeApi()..enqueue(await MkEvents.apiGatewayV2(MkRequest.get('/notes/nte_1')));
  await serveOneRoute(LambdaRuntime(api), {'CADENCE_ROUTE': 'DeleteNote'});
  expect(api.log, contains('POST /init/error'));
});
```

`runAdapterConformance` with `LambdaV2Adapter` runs the conformance suite through the loop. See
[conformance](../testing/conformance.md).

## Limits

- A buffered response is 6 MB at most, as JSON. For a larger body, use streaming with a Function URL.
- A function serves static files only from its deployment package, which is read-only. See
  [static files on Lambda](../guides/static-files.md#on-lambda).
- One environment serves one request at a time. Keep one database connection for each environment, and use RDS
  Proxy to limit the connections of many environments.

