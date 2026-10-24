# cadence_lambda

The AWS Lambda runtime of cadence, for the custom runtime `provided.al2023` on arm64. The same app serves the
requests of API Gateway, an Application Load Balancer or a function URL, and runs the jobs of SQS and EventBridge
Scheduler. This package is part of cadence 0.1, a pre-release.

## What it does

- **`LambdaRuntime`.** The invocation loop: `LambdaRuntime.fromEnvironment().serve(init:, dispatch:)` builds the
  app one time for each execution environment, and answers each invocation.
- **Event formats.** API Gateway v1 and v2, the Application Load Balancer and function URLs, with response
  streaming for a function URL.
- **`Dispatch`.** One function for each route, or one function for all routes.
- **Jobs.** SQS messages and EventBridge Scheduler events run the jobs of the app, with a dead letter for a job
  that fails for good.
- **`GatewayClaimsAuthenticator`.** Reads the claims that an API Gateway authorizer verified.
- **`HttpLambdaRuntimeClient`.** The client of the Runtime API. No method throws.

## Install

The package is not on pub.dev yet. Until it is, use a path dependency to a checkout of the cadence repository
(see [Installation](../../documentation/getting-started/installation.md)):

```yaml
dependencies:
  cadence_lambda:
    path: ../cadence/packages/cadence_lambda
```

When the package is on pub.dev, use `dart pub add cadence_lambda`.

## Example

Serve an app on Lambda. `bin/bootstrap.dart` calls this function:

<!-- sample: ../../documentation/samples/lib/runtimes/lambda.dart#bootstrap -->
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

[example/README.md](example/README.md) has one more example. `cadence infra export` writes the CDK or Terraform code
of the functions.

## Its place in the packages

- It depends on `cadence` and `cadence_contract`.
- It does not import `shelf`. The Runtime API is HTTP, so it uses `dart:io`.
- The stores of DynamoDB, S3 and SQS are in `cadence_aws`. `cadence_test` uses this package for the conformance of
  the Lambda events.

`dart run tool/check_imports.dart` checks the rules of the packages. See
[Packages](../../documentation/reference/packages.md).

## Documentation

- [Running on AWS Lambda](../../documentation/runtimes/lambda.md), [Deploying to AWS Lambda](../../documentation/runtimes/lambda-deploy.md)
  and [Operating on AWS Lambda](../../documentation/runtimes/lambda-operate.md)
- [DynamoDB, S3 and EMF](../../documentation/runtimes/aws.md)
