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
///
/// The library exports only its public API. The other parts of the package can change in each version.
library;

// The library imports itself, so that the references in the comment above can name the exported types.
import 'cadence_lambda.dart';

export 'src/alb_format.dart' show AlbFormat;
export 'src/api_gateway_v1_format.dart' show ApiGatewayV1Format;
export 'src/api_gateway_v2_format.dart' show ApiGatewayV2Format;
export 'src/dispatch.dart' show Dispatch, Dispatcher;
export 'src/event_format.dart' show EventFormat, EventFormats, isTextType;
export 'src/gateway_claims_authenticator.dart' show GatewayClaimsAuthenticator;
export 'src/invocation.dart' show Invocation;
export 'src/lambda_error.dart' show LambdaError;
export 'src/lambda_runtime.dart'
    show BufferedReply, LambdaHandle, LambdaInit, LambdaReply, LambdaRuntime, StreamedReply;
export 'src/payload_limits.dart' show lambdaBodyLimit;
export 'src/response_stream.dart' show InvokeMode, describeOnLambda, httpIntegrationResponseType;
export 'src/runtime_client.dart' show HttpLambdaRuntimeClient, LambdaRuntimeClient;
export 'src/scheduler_jobs.dart' show SchedulerEvent, answerSchedulerEvent;
export 'src/serve_scheduled.dart' show ServeScheduled;
export 'src/socket_limit_warnings.dart' show apiGatewayIdle, apiGatewayMessageBytes, socketLimitWarnings;
export 'src/sqs_jobs.dart' show DeadLetter, ServeJobs, SqsJobMessage, answerJobs, answerSqsBatch, isSqsBatch;
export 'src/websocket_events.dart' show WebSocketEventType, WebSocketEvents, answerWebSocket, webSocketEventTypeOf;
