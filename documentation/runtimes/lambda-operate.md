# Operating on AWS Lambda

Try an event on your machine with `cadence invoke`, read the logs in CloudWatch, stream large responses, and keep
the outbound calls inside the deadline of the invocation. This page describes cadence 0.1, a pre-release.

## When to use it

| You want | Use |
|---|---|
| To run one event through the app before a deployment | `cadence invoke event.json` |
| To find the logs of one request | The request id of Lambda in the summary line |
| A response larger than 6 MB, or the first bytes sooner | `InvokeMode.responseStream` with a Function URL |
| An outbound call that stops before Lambda stops the function | `ctx.timeLeft()` with any client, or `ctx.timeouts()` of `cadence_treble` |

## Invoke

`cadence invoke` builds the app with the tooling root, gives the event of a file to the Lambda adapter, and writes
the payload that the function gives to Lambda:

```sh
cadence invoke events/get-note.json
```

The event can be API Gateway v1 or v2, a Function URL, a load balancer, an SQS batch of jobs or an EventBridge
Scheduler event. Each caller is anonymous. A `404` or a `500` is an answer, so the exit code is 0. The exit code is
1 if the file is not a JSON object, the app does not build, or the adapter refuses the event. It is 78 if a
function of `cadence.yaml` does not agree with its contract. The jobs run
with the job store of the tooling root.

## Logs

The runtime of Lambda sends each line of the standard output and of the standard error to CloudWatch Logs. The
default `LogPolicy.json()` writes one JSON line for each log record, and one summary line for each request. See
[logs](../operations/logs.md).

- The request id of the request is the request id of the invocation, so the summary line and the `REPORT` line
  of Lambda have the same id. Each problem response has it in `x-request-id`.
- `LambdaRuntime.traceId()` gives the X-Ray trace header of the current invocation. Dart cannot change the
  environment of its process, so the runtime keeps the header in the zone of the invocation, not in
  `_X_AMZN_TRACE_ID`.
- With `EmfMetricExport`, the metrics are lines of the same log. See [DynamoDB, S3 and EMF](aws.md#metrics).

## Streaming

A buffered integration reads the full response, 6 MB at most. With response streaming, each chunk goes to the
client when the handler gives it, up to 200 MB. The function cannot see the invoke mode in the event, so tell the
runtime:

<!-- sample: ../samples/lib/runtimes/lambda.dart#stream -->
```dart
/// Serves the export of the notes behind a Function URL with the invoke mode `RESPONSE_STREAM`.
///
/// Each note goes to the client when the feed gives it. Thus the body can be larger than 6 MB.
Future<Checked<void>> serveExports(LambdaRuntime runtime, NoteFeed feed) => runtime.serve(
  init: () async => App.build<NoteFeed, NoteFeed>(
    routes: streamRoutes,
    root: feed,
    work: const UnitOfWork.none(reason: 'the export only reads'),
  ),
  invokeMode: .responseStream,
);
```

| Integration | Invoke mode |
|---|---|
| Function URL with `RESPONSE_STREAM` | `InvokeMode.responseStream` |
| API Gateway with the response transfer mode `STREAM` | `InvokeMode.responseStream` |
| Any other integration, and each load balancer | `InvokeMode.buffered`, the default |

The stream starts with a prelude: the status, the headers and the cookies as JSON. Then come 8 null bytes, then the
body. In buffered mode, the runtime writes a warning to the standard error for each streaming route at `init`
(`stream_buffered`), because Lambda reads such a stream into memory.

<!-- sample: ../samples/test/runtimes_lambda_test.dart#stream-test -->
```dart
test('a streamed response starts with the prelude, then 8 null bytes, then the body', () async {
  final api = MkRuntimeApi()..enqueue(await MkEvents.functionUrl(MkRequest.get('/notes:export')));
  await serveExports(LambdaRuntime(api), const _Feed([Note('Buy milk'), Note('Call Bo')]));

  final stream = api.takeStream().valueOrNull!;
  expect(stream.contentType, httpIntegrationResponseType);
  final split = _indexOfNulls(stream.bytes);
  expect(jsonDecode(utf8.decode(stream.bytes.sublist(0, split))), containsPair('statusCode', 200));
  expect(utf8.decode(stream.bytes.sublist(split + 8)), allOf(contains('Buy milk'), contains('Call Bo')));
});
```

## Request bodies

The payload of an invocation is 6 MB at most, and a binary body is base64, a third larger. Thus a body larger than
4.5 MB does not reach the app, and Lambda refuses it before the app can give `413`. At `init`, the runtime
writes a warning (`lambda_payload`) for each body limit above 4.5 MB: `SecurityPolicy.limits.bodyBytes`, and the
`maxBodyBytes` of each endpoint. Use [uploads](../guides/uploads.md) to S3 for larger files.

## Deadlines

The deadline of the invocation is the deadline of the request: `ctx.deadline`. An outbound call that goes past it
stops with the function, and the client gets an error from API Gateway. Cut the time limits of each call:

<!-- sample: ../samples/lib/runtimes/lambda.dart#deadline -->
```dart
/// Gives the time limits of a call to an other service: 10 seconds at most, and it ends 250 milliseconds before
/// the deadline of the invocation.
treble.Timeouts ratesTimeouts(RequestContext ctx) =>
    ctx.timeouts(policy: const treble.Timeouts(request: Duration(seconds: 10)));
```

Each limit is the smaller of the policy and the time to the deadline, less 250 milliseconds. If the time is
already less than the margin, each limit is 1 millisecond, and `checked()` gives `UpstreamTimedOut` at once. On a
server with no deadline, `ctx.timeouts()` gives the policy.

With another HTTP client, use `ctx.timeLeft()`: the time to the deadline less 250 milliseconds. See
[outbound calls](../operations/opentelemetry.md#outbound-calls).

The work after the response, for example the effects after the commit, also stops 250 milliseconds before the
deadline. The outbox relay delivers the entries that it did not reach.

## Tests

`MkRuntimeApi.takeStream()` gives the content type and the bytes of a streamed response. Give `enqueue` a
`timeout` to make an invocation with a short deadline. See [running on AWS Lambda](lambda.md#tests).

## Limits

- One execution environment serves one invocation at a time. A long stream holds the environment.
- The timeout of an HTTP API is 29 seconds, also for a function with a longer timeout.

