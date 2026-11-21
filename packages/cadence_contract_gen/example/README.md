# Example

An annotated request: the path, the query and the body in one class:

<!-- sample: ../../../documentation/samples/lib/guides/generated_contracts.dart#request -->
```dart
/// A request that makes a note in a board.
@IncomingRequest(name: 'IncomingCreateNote', body: .required)
final class IncomingCreateNote with _$IncomingCreateNoteMembers {
  /// Makes the request.
  const IncomingCreateNote({required this.boardId, required this.dryRun, required this.body});

  /// The id of the board, from the path.
  @Path('boardId')
  @Rule(TextRule(minLength: 1))
  final String boardId;

  /// If `true`, the service checks the note and does not keep it.
  @Query('dry_run')
  @Default(false)
  final bool dryRun;

  /// The note.
  @Body()
  final IncomingCreateNoteBody body;

  /// The contract of the request.
  static const contract = _$IncomingCreateNoteContract;
}
```

The samples package of the documentation generates and tests this code. See
[Generated contracts](../../../documentation/guides/generated-contracts.md).
