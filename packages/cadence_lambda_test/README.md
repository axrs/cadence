# cadence_lambda_test

Test tools for [`cadence_lambda`](../cadence_lambda/README.md), the AWS Lambda runtime of cadence. A test runs the
invocation loop with a Runtime API in memory, makes the event of each integration, or runs a compiled bootstrap
against a Runtime API over HTTP. This package is part of cadence 0.1, a pre-release.

## What it does

- **`MkRuntimeApi`.** The Runtime API in memory. Put an event in its queue, run the loop, and read the answer with
  `takeResponse`, `takeStream`, `takeError` or `takeInitError`.
- **`MkEvents`.** The event of each integration from an `MkRequest`: API Gateway v1 and v2, a Function URL and a
  load balancer, as the AWS documentation shows them. Also the events of EventBridge Scheduler and of an SQS batch.
- **`FakeRuntimeApiServer`.** A real HTTP server with the Runtime API, for a test of a compiled bootstrap.
- **Conformance adapters.** `LambdaV1Adapter`, `LambdaV2Adapter`, `FunctionUrlAdapter`, `AlbAdapter` and
  `CompiledBootstrapAdapter` run the conformance suite of `cadence_test` through the loop.

## Install

The package is not on pub.dev yet. Until it is, use a path dependency to a checkout of the cadence repository
(see [Installation](../../documentation/getting-started/installation.md)). It is a dev dependency:

```yaml
dev_dependencies:
  cadence_lambda_test:
    path: ../cadence/packages/cadence_lambda_test
```

When the package is on pub.dev, use `dart pub add dev:cadence_lambda_test`.

## Example

<!-- sample: ../../documentation/samples/test/runtimes_lambda_test.dart#test -->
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

See [AWS Lambda](../../documentation/runtimes/lambda.md#tests) and
[Conformance](../../documentation/testing/conformance.md#aws-lambda) for more.

## Its place in the packages

- It depends on `cadence`, `cadence_contract`, `cadence_lambda`, `cadence_test`, `matcher` and `test_api`.
- It is a separate package so that `cadence_test` does not depend on `cadence_lambda`, and an app on shelf only does
  not get Lambda.
