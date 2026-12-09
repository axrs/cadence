# cadence_aws

AWS stores for cadence: DynamoDB, S3, SQS and CloudWatch. The package signs its requests with its own Signature
Version 4 code, and uses no AWS SDK. This package is part of cadence 0.1, a pre-release.

## What it does

- **DynamoDB.** `DynamoDbClient`, `BatchedUnitOfWork` (the writes of a request in one `TransactWriteItems`),
  `DynamoIdempotencyStore`, `DynamoOutboxStore`, `DynamoRateLimitStore` and `DynamoPage`. `DynamoWebhookStore` keeps
  the subscriptions and the attempts of the outgoing webhooks of `cadence_webhooks`. `DynamoSessionStore` keeps the
  browser sessions of `Sessions` in `cadence_auth`.
- **S3.** `S3Client`, `S3UploadStore` for upload tickets, and `S3TraceStore`.
- **SQS.** `SqsClient`: the operations of SQS that cadence uses, to send, receive, delete and release messages.
- **Events to a broker.** `EventBridgePublisher`, `SnsPublisher` and `SqsPublisher` give the events of
  `EffectRoute.publish` to EventBridge, SNS or SQS, as CloudEvents. A FIFO topic or queue gets the ordering key as the
  group and the id of the effect as the deduplication id. `EventBridgeClient` and `SnsClient` make the calls.
- **Secrets Manager.** `SecretsManagerSource` reads the configuration of the app from a secret, one time at the start. A JSON object gives one variable for each key. Give it to `loadConfig` of `cadence`.
- **Parameter Store.** `ParameterStoreSource.path` reads each parameter under a path, and `ParameterStoreSource.names` reads the parameters that you name. Each `SecureString` is decrypted.
- **CloudWatch.** `EmfMetricExport` writes the metrics as log lines in the embedded metric format.
- **Credentials and signatures.** `AwsCredentials` reads the keys from the environment, and `SigV4` signs a
  request or presigns a URL.

## Install

The package is not on pub.dev yet. Until it is, use a path dependency to a checkout of the cadence repository
(see [Installation](../../documentation/getting-started/installation.md)):

```yaml
dependencies:
  cadence_aws:
    path: ../cadence/packages/cadence_aws
```

When the package is on pub.dev, use `dart pub add cadence_aws`.

## Example

Make the clients one time, from the variables that Lambda sets:

<!-- sample: ../../documentation/samples/lib/runtimes/aws.dart#root -->
```dart
/// The root of the notes on AWS: one client for each service, for the life of the process.
final class AwsNotesRoot {
  /// Makes the root with the [dynamo] and [s3] clients.
  const AwsNotesRoot({required this.dynamo, required this.s3});

  /// The client of DynamoDB.
  final DynamoDbClient dynamo;

  /// The client of S3.
  final S3Client s3;
}

/// Makes the root from the variables of the AWS SDKs. Lambda sets the credentials and the region.
///
/// If a variable is missing, gives a `Fail` with each issue of the two clients.
Checked<AwsNotesRoot> awsRoot([Map<String, String>? environment]) => Checked.both(
  DynamoDbClient.fromEnvironment(environment: environment),
  S3Client.fromEnvironment(environment: environment),
).map((clients) => AwsNotesRoot(dynamo: clients.$1, s3: clients.$2));
```

[example/README.md](example/README.md) has one more example. 

## Credentials

`AwsCredentials.fromEnvironment()` reads `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` and `AWS_SESSION_TOKEN`.
`AwsCredentials.regionFromEnvironment()` reads `AWS_REGION`. AWS Lambda sets all of them. Each returns a
`Checked`, with one issue for each missing variable.

## Signatures

<!-- sample: ../../documentation/samples/lib/packages/cadence_aws.dart#signatures -->
```dart
final signer = SigV4(credentials, region: 'eu-west-1', service: 'dynamodb');
final headers = signer.signHeaders(
  method: 'POST',
  url: endpoint,
  at: DateTime.now(),
  headers: {'x-amz-target': 'DynamoDB_20120810.GetItem'},
  body: body,
);

final s3 = SigV4(credentials, region: 'eu-west-1', service: 's3');
final url = s3.presign(method: 'PUT', url: objectUri, at: DateTime.now(), expires: const Duration(minutes: 15));
```

The signer does no I/O and does not read the clock. The tests check it against the worked examples of the AWS
documentation.

## The unit of work of DynamoDB

<!-- sample: ../../documentation/samples/lib/packages/cadence_aws.dart#work -->
```dart
final work = BatchedUnitOfWork<ShopRoot, ShopDeps>(
  client: (root) => root.dynamo, // one DynamoDbClient in the root
  bind: (root, batch, work) => ShopDeps.bound(root, batch, work),
  unbound: ShopDeps.unbound,
);
```

The stores of a request add their writes to `batch`, a `TransactWrite`. The commit sends all of them in one
`TransactWriteItems` call, so all of them happen, or none of them. Reads go to DynamoDB at once and see the data
before the commit.

## Tests on the AWS Emulator

The tests of the DynamoDB and S3 stores run on the [AWS Emulator](https://docs.aws.amazon.com/emulator/), a local
emulator of the AWS APIs from AWS. It needs no AWS account, and it checks each SigV4 signature. AWS publishes no
image, so build one from the Dockerfile of its guide (`docker build -t aws-emulator .`). Then:

```sh
dart test
```

The tests start the emulator with `AwsEmulatorContainer` of `package:cadence_aws/testing.dart`. The emulator uses
about 700 MiB of memory, so all the tests of a machine share one container, `cadence-aws-emulator`. The first
`acquire` starts it, and the last `release` removes it. The lock and the leases of the users are in
`~/.cadence/aws_emulator`. If Docker or Podman, or the image, is not on the machine,
`awsEmulatorSkip` skips the tests that need AWS.

To use an emulator that runs already, set `CADENCE_AWS_EMULATOR` to the folder where it writes its endpoint, its
credentials and its certificate authority, for example `CADENCE_AWS_EMULATOR=$HOME/.aws/emulator/9297 dart test`.
Then no container starts. If a test run stops before its last `release`, remove the container with
`docker rm --force cadence-aws-emulator`.

An app uses the emulator through the variables of the AWS SDKs: `AWS_ENDPOINT_URL`, `AWS_ACCESS_KEY_ID`,
`AWS_SECRET_ACCESS_KEY`, `AWS_REGION` and `AWS_CA_BUNDLE`. `DynamoDbClient.fromEnvironment` and
`S3Client.fromEnvironment` read each of them (see `AwsEndpoint`).

## Idempotency keys

<!-- sample: ../../documentation/samples/lib/packages/cadence_aws.dart#idempotency -->
```dart
bind: (root, batch, work) => ShopDeps.bound(
  root,
  batch,
  work,
  idempotency: DynamoIdempotencyStore(client: root.dynamo, batch: batch, table: 'cadence_idempotency'),
),
```

Make the table with `DynamoIdempotencyStore.tableDefinition('cadence_idempotency')`, and turn on the TTL of
DynamoDB for the attribute `ttl`. A claim holds the key for its lease, so a crashed request does not hold it for
longer. The response commits with the data of the request.

## The outbox

<!-- sample: ../../documentation/samples/lib/packages/cadence_aws.dart#outbox -->
```dart
// In a request: the entries go in the batch, and commit with the data.
final requestStore = DynamoOutboxStore(client: root.dynamo, table: 'cadence_outbox', batch: batch);

// In the relay: no batch.
final relayStore = DynamoOutboxStore(client: root.dynamo, table: 'cadence_outbox');
```

Make the table with `DynamoOutboxStore.tableDefinition('cadence_outbox')`. Its index `open` holds only the
pending and claimed entries.

## Rate limits

<!-- sample: ../../documentation/samples/lib/packages/cadence_aws.dart#rate-limits -->
```dart
// In the root, one store for the process:
final rateLimitStore = DynamoRateLimitStore(client: root.dynamo, table: 'cadence_rate_limits');

final app = App.build(
  routes: routes,
  root: root,
  work: unitOfWork(),
  rateLimits: RateLimits(store: rateLimitStore, defaults: appLimits),
);
```

Make the table with `DynamoRateLimitStore.tableDefinition('cadence_rate_limits')`, and turn on the TTL of DynamoDB
for the attribute `ttl`. All instances of the app share the counts. The store counts the same as
`InMemoryRateLimitStore`.

## Paging

<!-- sample: ../../documentation/samples/lib/packages/cadence_aws.dart#paging -->
```dart
// Each step gives a `Checked`: a bad cursor or a failed call gives its `Fail`, and the next step does not run.
Future<Checked<Page<Product>>> listProducts(PageRequest<ProductSort> page) =>
    DynamoPage.of(
      page,
      sorts: {
        ProductSort.createdAt: const DynamoSort(index: 'byCreatedAt', keys: ['pk', 'sk', 'createdAt']),
      },
      defaultSort: const DynamoSort(keys: ['pk', 'sk']),
    ).flatMap(
      (paging) =>
          dynamo('Query', paging.query({'TableName': 'products', 'KeyConditionExpression': 'pk = :shop'})).map(
            // The items made from `Items`, in the same order.
            (output) => paging.page(output, [
              for (final item in output['Items'] as List<Object?>? ?? const []) productOf(item),
            ]),
          ),
    );
```

The cursor holds the key of DynamoDB, and the engine signs it, so the wire shape is the same as for SQL. A filter of
DynamoDB applies after the read, so a page can have fewer items than the limit and still have a `next`.

## Uploads on S3

<!-- sample: ../../documentation/samples/lib/packages/cadence_aws.dart#uploads -->
```dart
final s3 = S3Client.fromEnvironment().valueOrNull!; // one client in the root
final store = S3UploadStore(client: s3, bucket: 'shop-uploads', prefix: 'shop/');
final uploads = Uploads<ShopDeps>(store: (deps) => deps.uploads, purposes: purposes);
```

The client of the app sends the bytes straight to S3 with the presigned URL of the ticket. The URL signs the
content type, the length and the SHA-256 checksum, so S3 refuses other bytes.

## Its place in the packages

- It depends on `cadence`, `cadence_contract`, `cadence_uploads` and `crypto`. It uses no AWS SDK.
- `cadence_lambda` serves an app on Lambda, and this package gives the stores of the app.

`dart run tool/check_imports.dart` checks the rules of the packages. See
[Packages](../../documentation/reference/packages.md).

## Documentation

- [DynamoDB, S3 and EMF](../../documentation/runtimes/aws.md)
- [Running on AWS Lambda](../../documentation/runtimes/lambda.md)
