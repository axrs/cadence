# Conformance suites for adapters and stores

Check that a runtime adapter gives the same responses as the engine, and that a store keeps the contract of its
interface. Each adapter and each store of cadence passes the same suites, and a new adapter or store of yours
must pass them too.

## When to use it

| You write | Run |
|---|---|
| A runtime adapter, for example a new server or a new event source | `runAdapterConformance` |
| An `IdempotencyStore` | `runIdempotencyStoreConformance` |
| An `OutboxStore` | `runOutboxStoreConformance` |
| A `JobStore` | `runJobStoreConformance` |
| A `RateLimitStore` | `runRateLimitStoreConformance` |
| A `SessionStore` | `runSessionStoreConformance` |
| An `OperationStore` | `runOperationStoreConformance` |
| An `UploadStore` | `runUploadStoreConformance` of `package:cadence_test/uploads.dart` |
| A `WebhookStore` of outgoing webhooks | `runWebhookStoreConformance` of `package:cadence_test/webhooks.dart` |
| A codec | `runCodecConformance` |
| The SQL of a list, for another database | `runKeysetConformance` and `runFilterConformance` |
| A handler on AWS Lambda | `MkRuntimeApi` and `MkEvents` of `cadence_lambda_test` |

## Adapters

The suite builds one app, `conformanceApp()`, that echoes each request. It sends each request of
`conformanceCases` two times: directly to `App.handle`, and through your adapter. The two responses must be the
same, apart from the request id and the headers that the transport adds. The cases cover a repeated query key,
cookies, two `Set-Cookie` headers, an empty body, `HEAD`, `OPTIONS`, a unicode path, `404`, `405`, a version in the
path and in a header, CORS from `conformanceOrigin`, and streams of NDJSON and CSV that end correctly or with a
problem item. The app also serves `conformanceFiles` with [`StaticFiles`](../guides/static-files.md) under `/files`:
a file, a `HEAD`, a range (`206` and `416`), a `304` and a dot segment (`404`). The route `/download/:kind` gives
a [download](../guides/streaming.md#downloads-and-ranges) as bytes and as a stream with a length, for the ranges of
the engine: `206`, `416`, an old `If-Range`, and two ranges as `multipart/byteranges`, also of a static file. A
separate test checks that an encoded `..` never gives a file outside `/files`. Under `/zipped`, the same files have
their `.gz` copy, and a request with `Accept-Encoding: br, gzip` gets it.

Implement `AdapterUnderTest`: `start` puts your transport in front of the app, `send` sends a `RawRequest`
through the transport and gives the response back, and `stop` stops it. This adapter of shelf opens a real port:

<!-- sample: ../samples/test/testing_conformance_test.dart#adapter -->
```dart
/// The shelf adapter under the suite: a real port on the loopback address, and a real HTTP client.
final class ShelfUnderTest implements AdapterUnderTest {
  HttpServer? _server;
  final _client = HttpClient()..autoUncompress = false;
  final _queue = AfterResponseQueue();

  /// The headers that `dart:io` adds. The suite ignores them.
  @override
  Set<String> get transportHeaders => {
    'date',
    'content-length',
    'transfer-encoding',
    'x-frame-options',
    'x-content-type-options',
    'x-xss-protection',
  };

  @override
  Future<void> start(App<Object?, Object?> app) async {
    final server = _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final handler = toShelf(app, afterResponse: _queue);
    server.listen((request) => handleHttpRequest(handler, request));
  }

  @override
  Future<RawResponse> send(RawRequest request) async {
    final server = _server!;
    final outgoing = await _client.openUrl(
      request.method.value,
      Uri.parse('http://${server.address.host}:${server.port}${request.uri}'),
    );
    for (final MapEntry(:key, :value) in request.headers.entries) {
      outgoing.headers
        ..noFolding(key)
        ..add(key, value, preserveHeaderCase: true);
    }
    await outgoing.addStream(request.body.read());
    final incoming = await outgoing.close();
    var headers = const Headers.empty();
    String? contentType;
    String? contentEncoding;
    incoming.headers.forEach((name, values) {
      for (final value in values) {
        switch (name) {
          case 'content-type':
            contentType = value;
          case 'content-encoding':
            contentEncoding = value;
          default:
            headers = headers.add(name, value);
        }
      }
    });
    final bytes = [for (final chunk in await incoming.toList()) ...chunk];
    return RawResponse(
      status: incoming.statusCode,
      headers: headers,
      body: EncodedBody.bytes(bytes, contentType: contentType, contentEncoding: contentEncoding),
    );
  }

  @override
  Future<void> stop() async {
    _client.close(force: true);
    await _server?.close(force: true);
    await _queue.drain();
  }
}
```

Then run the suites:

<!-- sample: ../samples/test/testing_conformance_test.dart#suites -->
```dart
runAdapterConformance('InMemoryAdapter', InMemoryAdapter.new); // The reference, with no transport.
runAdapterConformance('ShelfUnderTest', ShelfUnderTest.new);
runAdapterConformance('LambdaV2Adapter', LambdaV2Adapter.new); // API Gateway HTTP APIs.

runIdempotencyStoreConformance('FakeIdempotencyStore', () async => FakeIdempotencyStoreUnderTest());
runOutboxStoreConformance('FakeOutboxStore', () async => FakeOutboxStoreUnderTest());
runJobStoreConformance('FakeJobStore', () async => FakeJobStoreUnderTest());
runRateLimitStoreConformance('InMemoryRateLimitStore', () async => InMemoryRateLimitStoreUnderTest());
runSessionStoreConformance('InMemorySessionStore', () async => InMemorySessionStoreUnderTest());
```

| Adapter | Package | What it tests |
|---|---|---|
| `InMemoryAdapter` | `cadence_test` | The reference: no transport, a new request id for each request, and the body as a stream |
| `LambdaV1Adapter`, `LambdaV2Adapter` | `cadence_lambda_test` | API Gateway REST APIs (payload 1.0) and HTTP APIs (payload 2.0) |
| `FunctionUrlAdapter`, `AlbAdapter` | `cadence_lambda_test` | Lambda Function URLs, and a load balancer |
| `CompiledBootstrapAdapter` | `cadence_lambda_test` | A bootstrap compiled with `dart compile exe`, against `FakeRuntimeApiServer` |

The Lambda adapters send each request as an event through the invocation loop. A response header in
`conformanceListHeaders` can come as one line with commas, so the adapter splits it again. `comparableResponse`
and `responseOf` give the form of a response that the suite compares.

## Stores

Each store suite has an `*UnderTest` interface: the store, a way to move its time forward, and `close`. The suite
calls the function for each test, so each test gets a new, empty store. The fakes of `cadence_test` pass each suite,
and so do the stores of `cadence_sql` (Postgres), `cadence_sqlite` and `cadence_aws` (DynamoDB and S3).

| Suite | What it checks |
|---|---|
| Idempotency store | A new key, a key in progress, a reused key, a replay, a release, the end of a lease and of a retention, and the scope |
| Outbox store | Claims with a lease, the eager grace, one entry at a time for an ordering key, retry later, dead, a duplicate effect id, a rollback, and two relays |
| Job store | Each field of a job, one job for each id and slot, the `dedupeKey`, claims with a lease, finish, requeue, dead, and `lastScheduled` |
| Rate-limit store | Each algorithm with a burst and a cost, the calendar windows, no count if one policy limits, and requests at the same time |

## AWS Lambda

The package `cadence_lambda_test` has the test tools of Lambda. Add it as a dev dependency next to `cadence_test`.
`MkRuntimeApi` is the Runtime API of Lambda in memory. Put an event in its queue, run the loop, and read the
answer. `MkEvents` makes the event of each integration from an `MkRequest`:

<!-- sample: ../samples/test/testing_conformance_test.dart#lambda -->
```dart
test('an event of API Gateway goes through the Lambda loop to the app', () async {
  final event = await MkEvents.apiGatewayV2(MkRequest.get('/notes/nte_1'));
  final api = MkRuntimeApi()..enqueue(event);
  await LambdaRuntime(api).serve(
    init: () => buildNotesApp((notes: NoteStore({'nte_1': const Note('Buy milk')}))),
  );
  final response = api.takeResponse();
  expect(response, isPass(containsPair('statusCode', 200)));
  expect(api.log, contains('POST /invocation/request-1/response'));
});
```

| Helper | What it does |
|---|---|
| `MkEvents.apiGatewayV1`, `.apiGatewayV2`, `.functionUrl`, `.alb` | The event of an HTTP integration, as the AWS documentation shows it |
| `MkEvents.scheduler(job, slot)`, `MkEvents.sqs(jobs)` | The events of EventBridge Scheduler and of an SQS batch of jobs |
| `api.takeResponse()`, `takeStream()`, `takeError()`, `takeInitError()` | The answers of the function. `StreamedResponse` is a streamed answer |
| `FakeRuntimeApiServer` | A real HTTP server with the Runtime API, for a test of the compiled bootstrap. `result(id)` gives an `MkInvocationResult` |

## Limits

- The adapter suite compares responses. It does not measure speed: see the benchmark of the local servers.
- A store suite needs a real database for a real store. The tests of `cadence_sql` use Postgres in Docker.
