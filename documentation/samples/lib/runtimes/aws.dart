/// The samples of the guide to the AWS stores.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_contract/cadence_contract.dart';

// #docregion root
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
// #enddocregion root

// #docregion deps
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
// #enddocregion deps

// #docregion tables
/// The input of `CreateTable` for each table of the stores. Make the tables in the infrastructure, not in the app.
final notesTables = [
  DynamoOutboxStore.tableDefinition('notes_outbox'),
  DynamoIdempotencyStore.tableDefinition('notes_idempotency'),
  DynamoRateLimitStore.tableDefinition('notes_rate_limits'),
  DynamoSessionStore.tableDefinition('notes_sessions'),
];
// #enddocregion tables

// #docregion emf
/// The telemetry of the notes on Lambda. Each metric is one line of EMF on the standard output.
const lambdaObservability = Observability(
  metrics: EmfMetricExport(namespace: 'Notes', dimensions: {'service': 'notes'}),
);
// #enddocregion emf
