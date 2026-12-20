# DynamoDB, S3 and EMF

Keep the data, the outbox, the idempotency keys and the rate limits of an app in DynamoDB, the uploads and the
traces in S3, and write the metrics in the CloudWatch Embedded Metric Format (EMF). `cadence_aws` signs its own
requests and uses no AWS SDK.

## When to use it

| You want | Use |
|---|---|
| The writes of a request in one transaction of DynamoDB | `BatchedUnitOfWork` |
| Effects that commit with the data | `DynamoOutboxStore` |
| Idempotency keys that all instances share | `DynamoIdempotencyStore` |
| Rate limits that all instances share | `DynamoRateLimitStore` |
| Browser sessions that all instances share | `DynamoSessionStore` |
| Uploads that the client sends straight to S3 | `S3UploadStore` |
| Decision traces in a bucket | `S3TraceStore` |
| Metrics on Lambda with no agent and no call | `EmfMetricExport` |
| A relational database | `cadence_sql` with Postgres. See [containers](containers.md#postgres) |

## Setup

Make one client for each service in the root. `fromEnvironment` reads the variables of the AWS SDKs. Lambda sets
the credentials and the region:

<!-- sample: ../samples/lib/runtimes/aws.dart#root -->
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

If a variable is missing, the `Fail` names each one, and `App.build` does not run.

## The unit of work

`BatchedUnitOfWork` gives each request a `TransactWrite`. The stores of the request add their writes to it, and the
commit sends all of them in one `TransactWriteItems` call, so all of them happen, or none of them:

<!-- sample: ../samples/lib/runtimes/aws.dart#deps -->
```dart
/// The dependencies of one request. Each store adds its writes to the [batch] of the work.
final class AwsNotesDeps {
  /// Makes the dependencies with the [root] and the [batch] of the work.
  AwsNotesDeps(this.root, this.batch);

  /// The root of the process.
  final AwsNotesRoot root;

  /// The writes of the request. The commit sends them in one transaction.
  final TransactWrite batch;

  /// Adds the note to the batch.
  Checked<void> saveNote(String id, String text) => batch.put('notes', {
    'pk': {'S': id},
    'text': {'S': text},
  });

  /// The outbox. Its entries commit with the notes.
  OutboxStore get outbox => DynamoOutboxStore(client: root.dynamo, table: 'notes_outbox', batch: batch);

  /// The idempotency keys. The response commits with the notes.
  IdempotencyStore get idempotency =>
      DynamoIdempotencyStore(client: root.dynamo, batch: batch, table: 'notes_idempotency');
}

/// The unit of work: one `TransactWriteItems` call for each request.
final notesWork = BatchedUnitOfWork<AwsNotesRoot, AwsNotesDeps>(
  client: (root) => root.dynamo,
  bind: (root, batch, work) => AwsNotesDeps(root, batch),
);
```

Give the stores to `App.build`:

```dart
App.build<AwsNotesRoot, AwsNotesDeps>(
  root: root,
  work: notesWork,
  effects: EffectHandling(outbox: (deps) => deps.outbox),
  idempotency: IdempotencyKeys(store: (deps) => deps.idempotency),
  routes: [...],
);
```

- Reads go to DynamoDB at once, and do not see the writes of the batch.
- A batch takes 100 items at most. The 101st write gives a `Fail` with `TooLarge`.
- A transaction conflict makes the work try again, 3 attempts by default (`retry`).
- The isolation and the read-only mode of `WorkOptions` do not apply to DynamoDB.

## Tables

Each store gives the input of `CreateTable` for its table. Make the tables in CDK or Terraform, not in the app:

<!-- sample: ../samples/lib/runtimes/aws.dart#tables -->
```dart
/// The input of `CreateTable` for each table of the stores. Make the tables in the infrastructure, not in the app.
final notesTables = [
  DynamoOutboxStore.tableDefinition('notes_outbox'),
  DynamoIdempotencyStore.tableDefinition('notes_idempotency'),
  DynamoRateLimitStore.tableDefinition('notes_rate_limits'),
  DynamoSessionStore.tableDefinition('notes_sessions'),
];
```

| Table | Key | Notes |
|---|---|---|
| Outbox | `pk` | The index `open` holds only the pending and claimed entries. The relay reads it in sequence |
| Idempotency | `pk` | Turn on the TTL of DynamoDB for `ttl`. A claim holds the key only for its lease |
| Rate limits | `pk` | Turn on the TTL of DynamoDB for `ttl`. The store counts the same as `InMemoryRateLimitStore` |
| Sessions | `pk` | The hash of the id of a session. Turn on the TTL for `ttl` (`DynamoSessionStore.timeToLive`): it has the absolute end. `purge` removes the sessions that ended earlier |

The relay uses the outbox store with no batch: `DynamoOutboxStore(client: root.dynamo, table: 'notes_outbox')`.
For paging with the keys of DynamoDB, see `DynamoPage` in the
[`cadence_aws` README](../../packages/cadence_aws/README.md#paging).

## S3

| Store | Keys | Notes |
|---|---|---|
| `S3UploadStore(client:, bucket:, prefix:)` | `<prefix>pending/<uploadId>`, then `<prefix>objects/<uploadId>`, and `<prefix>records/<uploadId>.json` | The presigned `PUT` signs the type, the length and, if the client gives it, the SHA-256, so S3 refuses other bytes. When the bytes are there, the store copies them to `objects/`, which no URL writes. See [uploads](../guides/uploads.md) |
| `S3TraceStore(client:, bucket:, prefix:)` | One object for each trace | Give it to `TracePolicy(store:)`. `cadence trace --env` reads it. See [traces](../operations/traces.md) |

Add a lifecycle rule to the bucket, so that S3 deletes the old pending uploads and the old traces.

If your app calls `S3Client` directly, `send`, `presign` and `objectUri` refuse a key with a `.` or `..` segment.
They give a `Fail` with `cadence.invalid_format` and send nothing. A `Uri` removes those segments, so the request
would go to a different key, or with path style to a different bucket.

## Metrics

`EmfMetricExport` writes each measurement as one line of JSON on the standard output. Lambda sends the line to
CloudWatch Logs, and CloudWatch makes the metric from it. The response does not wait for a call:

<!-- sample: ../samples/lib/runtimes/aws.dart#emf -->
```dart
/// The telemetry of the notes on Lambda. Each metric is one line of EMF on the standard output.
const lambdaObservability = Observability(
  metrics: EmfMetricExport(namespace: 'Notes', dimensions: {'service': 'notes'}),
);
```

Each dimension of the measurement and each of the `dimensions` of the export becomes a dimension of the metric. A
measurement with more than 30 dimensions, or with a value that is not finite, is dropped. See
[metrics and health](../operations/metrics-and-health.md) for the standard metrics.

## Tests

The sample test makes the root from a map, puts a note in the batch with no network, and checks one EMF line. The
tests of `cadence_aws` run each store on the AWS Emulator, a local emulator of the AWS APIs that checks each SigV4
signature. AWS publishes no image, so build it one time. Copy the Dockerfile of the
[guide to the AWS Emulator](https://docs.aws.amazon.com/emulator/) to an empty folder, and run there:

```sh
docker build -t aws-emulator .
```

Then run the tests:

```sh
dart test
```

The tests start the emulator in a container when the first test needs it, share it, and remove it after the last
test. `AwsEmulatorContainer` of `package:cadence_aws/testing.dart` does the same for the tests of an app: call
`acquire` in `setUpAll`, give its `environment` (`AWS_ENDPOINT_URL`, `AWS_CA_BUNDLE` and the other variables of the AWS
SDKs) to the `fromEnvironment` constructors, and call `release` in `tearDownAll`. With no Docker or Podman, or no image,
`awsEmulatorSkip` skips these tests. See the
[`cadence_aws` README](../../packages/cadence_aws/README.md#tests-on-the-aws-emulator).

## Limits

- `BatchedUnitOfWork` has no read in the transaction. Use a condition on the write, for example
  `attribute_not_exists(pk)`, to check a value at the commit.
- The package has no store for jobs on DynamoDB. The jobs on Lambda use SQS. See [jobs](../guides/jobs.md).
