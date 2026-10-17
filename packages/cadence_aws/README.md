# cadence_aws

AWS stores for cadence: DynamoDB, S3 and CloudWatch. The package signs its requests with its own Signature
Version 4 code, and uses no AWS SDK.

## Credentials

`AwsCredentials.fromEnvironment()` reads `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` and `AWS_SESSION_TOKEN`.
`AwsCredentials.regionFromEnvironment()` reads `AWS_REGION`. AWS Lambda sets all of them. Each returns a
`Checked`, with one issue for each missing variable.

## Signatures

```dart
final signer = SigV4(credentials, region: 'eu-west-1', service: 'dynamodb');
final headers = signer.signHeaders(method: 'POST', url: endpoint, at: DateTime.now(), headers: {...}, body: body);

final s3 = SigV4(credentials, region: 'eu-west-1', service: 's3');
final url = s3.presign(method: 'PUT', url: objectUrl, at: DateTime.now(), expires: const Duration(minutes: 15));
```

The signer does no I/O and does not read the clock. The tests check it against the worked examples of the AWS
documentation.

## The unit of work of DynamoDB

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
mkdir -p ~/.aws/emulator
docker run -d --rm --memory=2g --memory-swap=2g -p 127.0.0.1:9297:9297   -v "$HOME/.aws/emulator:/home/emulator/.aws/emulator" aws-emulator -p 9297 -t off
CADENCE_AWS_EMULATOR=$HOME/.aws/emulator/9297 dart test
```

At each start, the emulator writes its endpoint, new credentials and its certificate authority to
`~/.aws/emulator/9297`. The tests read them from there. If `CADENCE_AWS_EMULATOR` is not set, the tests that need
AWS are skipped.

An app uses the emulator through the variables of the AWS SDKs: `AWS_ENDPOINT_URL`, `AWS_ACCESS_KEY_ID`,
`AWS_SECRET_ACCESS_KEY`, `AWS_REGION` and `AWS_CA_BUNDLE`. `DynamoDbClient.fromEnvironment` and
`S3Client.fromEnvironment` read each of them (see `AwsEndpoint`).

## Idempotency keys

```dart
bind: (root, batch, work) => ShopDeps.bound(
  root,
  batch,
  idempotency: DynamoIdempotencyStore(client: root.dynamo, batch: batch, table: 'cadence_idempotency'),
),
```

Make the table with `DynamoIdempotencyStore.tableDefinition('cadence_idempotency')`, and turn on the TTL of
DynamoDB for the attribute `ttl`. A claim holds the key for its lease, so a crashed request does not hold it for
longer. The response commits with the data of the request.

## The outbox

```dart
// In a request: the entries go in the batch, and commit with the data.
outbox: DynamoOutboxStore(client: root.dynamo, table: 'cadence_outbox', batch: batch),

// In the relay: no batch.
final relayStore = DynamoOutboxStore(client: root.dynamo, table: 'cadence_outbox');
```

Make the table with `DynamoOutboxStore.tableDefinition('cadence_outbox')`. Its index `open` holds only the
pending and claimed entries.

## Rate limits

```dart
// In the root, one store for the process:
final rateLimitStore = DynamoRateLimitStore(client: dynamo, table: 'cadence_rate_limits');

App.build(…, rateLimits: RateLimits(store: (root) => root.rateLimitStore, defaults: […]));
```

Make the table with `DynamoRateLimitStore.tableDefinition('cadence_rate_limits')`, and turn on the TTL of DynamoDB
for the attribute `ttl`. All instances of the app share the counts. The store counts the same as
`InMemoryRateLimitStore`.

## Paging

```dart
final paging = DynamoPage.of(page, sorts: {
  ProductSort.createdAt: DynamoSort(index: 'byCreatedAt', keys: ['pk', 'sk', 'createdAt']),
}, defaultSort: DynamoSort(keys: ['pk', 'sk']));
final output = await dynamo.call('Query', paging.query({'TableName': 'products', …}));
return paging.page(output, items); // the items made from output['Items'], in the same order
```

The cursor holds the key of DynamoDB, and the engine signs it, so the wire shape is the same as for SQL. A filter of
DynamoDB applies after the read, so a page can have fewer items than the limit and still have a `next`.

## Uploads on S3

```dart
final s3 = S3Client.fromEnvironment().valueOrNull!; // one client in the root
final store = S3UploadStore(client: s3, bucket: 'shop-uploads', prefix: 'shop/');
final uploads = Uploads<ShopDeps>(store: (deps) => deps.uploads, purposes: purposes);
```

The client of the app sends the bytes straight to S3 with the presigned URL of the ticket. The URL signs the
content type, the length and the SHA-256 checksum, so S3 refuses other bytes.
