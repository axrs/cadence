/// AWS stores for cadence: DynamoDB, S3, SQS and CloudWatch.
///
/// The package signs its requests with its own Signature Version 4 code, and uses no AWS SDK.
///
/// ## DynamoDB
///
/// - [DynamoDbClient]: calls the DynamoDB API.
/// - [BatchedUnitOfWork] and [TransactWrite]: the writes of a request in one `TransactWriteItems` call.
/// - [DynamoIdempotencyStore], [DynamoOutboxStore] and [DynamoRateLimitStore]: the stores of the conventions.
/// - [DynamoSessionStore]: the browser sessions of `Sessions` in `cadence_auth`.
/// - [DynamoPage] and [DynamoSort]: page a `Query` with the signed cursors of cadence.
///
/// ## S3 and SQS
///
/// - [S3Client]: calls S3. [S3UploadStore] keeps the uploads in a bucket, and [S3TraceStore] keeps the traces.
/// - [SqsClient]: the operations of SQS that cadence uses.
///
/// ## CloudWatch, credentials and signatures
///
/// - [EmfMetricExport]: writes the metrics for CloudWatch as log lines.
/// - [AwsCredentials]: reads the keys and the region from the environment.
/// - [SigV4]: signs a request with headers, or presigns a URL.
library;

// The library imports itself, so that the references in the comment above can name the exported types.
import 'cadence_aws.dart';

export 'src/api_gateway_sockets.dart';
export 'src/aws_credentials.dart';
export 'src/aws_endpoint.dart';
export 'src/batched_unit_of_work.dart';
export 'src/dynamo_connection_store.dart';
export 'src/dynamo_db_client.dart';
export 'src/dynamo_idempotency_store.dart';
export 'src/dynamo_outbox_store.dart';
export 'src/dynamo_page.dart';
export 'src/dynamo_rate_limit_store.dart';
export 'src/dynamo_session_store.dart';
export 'src/dynamo_webhook_store.dart';
export 'src/emf_metric_export.dart';
export 'src/event_clients.dart';
export 'src/event_publishers.dart';
export 'src/parameter_store.dart';
export 'src/s3_client.dart';
export 'src/s3_trace_store.dart';
export 'src/s3_upload_store.dart';
export 'src/secrets_manager.dart';
export 'src/sig_v4.dart';
export 'src/sqs_client.dart';
