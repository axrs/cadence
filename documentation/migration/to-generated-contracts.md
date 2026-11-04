# Moving contracts to the generator

Change hand-written contracts into annotated classes one at a time, with no change that a client can see. The
contract snapshots prove it. This page describes cadence 0.1, a pre-release.

## When to use it

Use this page when a service has hand-written `Contract` and `RequestContract` values, and you want
`build_runner` to write them. You do not have to move: a hand-written contract is also correct. The lint `prefer_generated_contracts` shows each hand-written
contract as info.

Some contracts stay hand-written. [Generated contracts](../guides/generated-contracts.md#limits) lists them.

## Before

A request and its body, written by hand:

<!-- sample: ../samples/lib/migration/to_generator_before.dart#request -->
```dart
/// A request that renames a note.
final class IncomingRenameNote {
  /// Makes the request.
  const IncomingRenameNote({required this.noteId, required this.notify, required this.body});

  /// The id of the note, from the path.
  final String noteId;

  /// Whether to tell the other users of the note.
  final bool notify;

  /// The new title.
  final IncomingRenameBody body;

  /// The contract of the request.
  static const contract = RequestContract<IncomingRenameNote>(
    name: 'IncomingRenameNote',
    read: _read,
    body: .required,
  );

  static Checked<IncomingRenameNote> _read(RequestReader r) {
    final noteId = r.path('noteId', const Described(RenameRules.noteId, 'The id of the note, from the path.'));
    final notify = r.queryOr('notify', const Described(Flag(), 'Whether to tell the other users of the note.'), false);
    final body = r.body(Described(IncomingRenameBody.contract.schema, 'The new title.'));
    return r.build(() => IncomingRenameNote(noteId: noteId.value, notify: notify.value, body: body.value));
  }
}
```

<!-- sample: ../samples/lib/migration/to_generator_before.dart#body -->
```dart
/// The body of a request that renames a note.
final class IncomingRenameBody {
  /// Makes the body.
  const IncomingRenameBody({required this.title});

  /// The new title of the note.
  final String title;

  /// The contract of the body.
  static const contract = Contract<IncomingRenameBody>(
    name: 'IncomingRenameBody',
    schema: ObjectRule(_read),
    toData: _toData,
  );

  static Checked<IncomingRenameBody> _read(ObjectReader f) {
    final title = f.required('title', const Described(RenameRules.title, 'The new title of the note.'));
    return f.build(() => IncomingRenameBody(title: title.value));
  }

  static Object? _toData(IncomingRenameBody body) => {'title': body.title};
}
```

## Steps

1. **Add the snapshot test**, if the service does not have it. [Contract tests](../testing/contracts.md) shows
   `expectContractSnapshots`. Commit the snapshot files. They are the proof that the move changes nothing.
2. **Give each field its description.** The generator puts the dartdoc of each field in a `Described` rule. Put
   the same text in the hand-written contract: `const Described(RenameRules.title, 'The new title of the note.')`.
   A new description is a safe change, so the snapshot test writes the new file. Commit it.
3. **Make each rule `const`.** An annotation accepts only a constant. The lint `rules_must_be_const` finds each rule
   that is not `const`.
4. **Add the generator.** Add `build_runner` and `cadence_contract_gen` to `dev_dependencies` of the contracts
   package. See [the setup](../guides/generated-contracts.md#setup).
5. **Annotate the class.** Keep the name of the contract, the keys and the rules. For a `RequestContract`, the
   quick fix `ConvertToAnnotations` of the lint `prefer_generated_contracts` does this step in the IDE. It adds the
   annotations, the `part` line and `_$<Name>Contract`, and removes the `read` method.
6. **Run the generator:** `dart run build_runner build`.
7. **Run the tests.** The snapshot test must pass with no new file. If the snapshot changes, compare the
   annotations with the hand-written reader: a missing `@Default`, a different key or a different rule.

## After

The same contracts, with annotations:

<!-- sample: ../samples/lib/migration/to_generator_after.dart#request -->
```dart
/// A request that renames a note.
@IncomingRequest(name: 'IncomingRenameNote', body: .required)
final class IncomingRenameNote {
  /// Makes the request.
  const IncomingRenameNote({required this.noteId, required this.notify, required this.body});

  /// The id of the note, from the path.
  @Path('noteId')
  @Rule(RenameRules.noteId)
  final String noteId;

  /// Whether to tell the other users of the note.
  @Query('notify')
  @Default(false)
  final bool notify;

  /// The new title.
  @Body()
  final IncomingRenameBody body;

  /// The contract of the request.
  static const contract = _$IncomingRenameNoteContract;
}
```

<!-- sample: ../samples/lib/migration/to_generator_after.dart#body -->
```dart
/// The body of a request that renames a note.
@IncomingBody(name: 'IncomingRenameBody')
final class IncomingRenameBody {
  /// Makes the body.
  const IncomingRenameBody({required this.title});

  /// The new title of the note.
  @Rule(RenameRules.title)
  final String title;

  /// The contract of the body.
  static const contract = _$IncomingRenameBodyContract;
}
```

The generated contract also has `toRequest`, which a Dart client uses to send the request, and the members mixin
`_$<Name>Members` if you want `==`, `hashCode`, `toString` and `copyWith`.

## Tests

The snapshot test is the main check. While you move a contract, you can also keep the hand-written contract in a
test library and compare the descriptions:

<!-- sample: ../samples/test/migration_to_generator_test.dart#same -->
```dart
test('the generated contracts have the same description as the hand-written contracts', () {
  expect(
    after.IncomingRenameNote.contract.describe().toData(),
    before.IncomingRenameNote.contract.describe().toData(),
  );
  expect(
    after.IncomingRenameBody.contract.describe().toData(),
    before.IncomingRenameBody.contract.describe().toData(),
  );
});
```

Remove the hand-written contract when the move is complete.

## Limits

- The quick fix knows only a `RequestContract` whose `read` method has the form `final x = r.path(…)` (also
  `query`, `queryOr`, `header`, `cookie`, `body` and `bodyOr`) and ends with `return r.build(…)`. For another form,
  and for a `Contract`, annotate the class by hand.
- An outgoing contract that leaves out a `null` key changes its Data if you move it: the generated contract writes
  the key with `null`. Keep that contract by hand.

