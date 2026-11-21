# Example

Test a function with no AWS account. The test sends API Gateway events to the runtime:

<!-- sample: ../../../documentation/samples/test/runtimes_lambda_test.dart#test -->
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

The samples package of the documentation runs this test. See [AWS
Lambda](../../../documentation/runtimes/lambda.md).
