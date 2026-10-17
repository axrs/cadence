/// AWS stores for cadence: DynamoDB, S3 and CloudWatch.
///
/// The package signs its requests with its own Signature Version 4 code, and uses no AWS SDK.
///
/// - `AwsCredentials` reads the keys from the environment.
/// - `SigV4` signs a request with headers, or presigns a URL.
/// - `DynamoDbClient` calls the DynamoDB API.
/// - `DynamoIdempotencyStore` keeps the idempotency keys, with a leased claim.
/// - `DynamoOutboxStore` keeps the outbox.
/// - `DynamoRateLimitStore` counts the requests of the rate limits.
/// - `DynamoPage` pages a `Query` with the signed cursors of cadence.
/// - `BatchedUnitOfWork` commits the writes of a request in one `TransactWriteItems` call.
library;

export 'src/aws_credentials.dart';
export 'src/batched_unit_of_work.dart';
export 'src/dynamo_db_client.dart';
export 'src/dynamo_idempotency_store.dart';
export 'src/dynamo_outbox_store.dart';
export 'src/dynamo_page.dart';
export 'src/dynamo_rate_limit_store.dart';
export 'src/sig_v4.dart';
