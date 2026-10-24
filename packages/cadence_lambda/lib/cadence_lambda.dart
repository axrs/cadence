/// The AWS Lambda runtime of cadence, for the custom runtime `provided.al2023`.
///
/// ## Serve an app
///
/// - [LambdaRuntime]: the invocation loop. [LambdaRuntime.serve] builds the app one time for each execution
///   environment, and answers each invocation.
/// - [Dispatch] and [Dispatcher]: which app or which routes answer an invocation.
/// - [EventFormat], [ApiGatewayV1Format], [ApiGatewayV2Format] and [AlbFormat]: the HTTP events of AWS.
/// - [InvokeMode]: a buffered response, or a streamed response of a function URL.
/// - [GatewayClaimsAuthenticator]: the claims that an API Gateway authorizer verified.
///
/// ## Jobs
///
/// - [answerJobs] and [answerSqsBatch]: run the jobs of the SQS messages of an invocation.
/// - [answerSchedulerEvent] and [SchedulerEvent]: run a scheduled job from EventBridge Scheduler.
/// - [DeadLetter]: where a job that fails for good goes.
///
/// ## The Runtime API
///
/// - [LambdaRuntimeClient] and [HttpLambdaRuntimeClient]: the client of the Runtime API. No method throws.
/// - [Invocation] and [LambdaError]: one invocation, and an error for the Runtime API.
library;

// The library imports itself, so that the references in the comment above can name the exported types.
import 'cadence_lambda.dart';

export 'src/alb_format.dart';
export 'src/api_gateway_v1_format.dart';
export 'src/api_gateway_v2_format.dart';
export 'src/dispatch.dart';
export 'src/event_format.dart';
export 'src/gateway_claims_authenticator.dart';
export 'src/invocation.dart';
export 'src/lambda_error.dart';
export 'src/lambda_runtime.dart';
export 'src/payload_limits.dart';
export 'src/response_stream.dart';
export 'src/runtime_client.dart';
export 'src/scheduler_jobs.dart';
export 'src/serve_scheduled.dart';
export 'src/sqs_jobs.dart';
