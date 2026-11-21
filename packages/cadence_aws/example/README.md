# Example

The dependencies of one request: a store in the unit of work of the request:

<!-- sample: ../../../documentation/samples/lib/runtimes/aws.dart#deps -->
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

The samples package of the documentation compiles this code. See [AWS
stores](../../../documentation/runtimes/aws.md).
