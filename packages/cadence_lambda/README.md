# cadence_lambda

The AWS Lambda runtime of cadence, for the custom runtime `provided.al2023` on arm64.

Status: **pre-release**. This version has the client of the Runtime API. The invocation loop, the event formats and
the jobs come later.

```dart
final client = HttpLambdaRuntimeClient(Platform.environment['AWS_LAMBDA_RUNTIME_API']!);
switch (await client.next()) {
  case Pass(value: final invocation):
    await client.respond(invocation.requestId, {'statusCode': 204});
  case Fail(:final issues):
    print(issues);
}
```

No method throws. Each method gives a `Fail` with `Unavailable` if the Runtime API does not answer, or answers with
an unexpected status.
