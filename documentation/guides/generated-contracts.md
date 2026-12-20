# Generated contracts

Annotate a class, and `cadence_contract_gen` writes its contract with `build_runner`: the rule that reads Data, the
`toData` that writes it, the descriptions, and the members of a value class.

## When to use it

Use the generator for most contracts. A generated contract and a hand-written contract use the same runtime API
(`Contract`, `ObjectRule`, `RequestContract`), so you can mix them in one app and move a contract either way.

| Write it with the generator | Write it by hand |
|---|---|
| A request: its path, query, header, cookie and body fields | A body that the handler reads into a `String` or a record |
| A body object, strict or not | An outgoing object that leaves out a key with the value `null` |
| A response or an event, with wire keys and wire names | A request that uses a reader of the core, for example `r.page` for pages |
| A sealed union with a discriminator | A shape that the generator does not support yet |

[Contracts](../concepts/contracts.md) explains the runtime API and the hand-written form.

## Setup

Add the generator and `build_runner` to `dev_dependencies` of the contracts package:

```yaml
dev_dependencies:
  build_runner: ^2.15.1
  cadence_contract_gen: ^1.0.0
```

Write the rules as `const` values, because an annotation accepts only a constant. The lint `rules_must_be_const`
finds a rule that is not `const`:

<!-- sample: ../samples/lib/guides/generated_contracts.dart#rules -->
```dart
/// The rules of a note. Each rule is `const`, so that an annotation can use it.
abstract final class NoteRules {
  /// The title of a note.
  static const title = TextRule(trim: true, minLength: 1, maxLength: 80);

  /// The public id of a note.
  static const id = TextRule(maxLength: 64, pattern: r'^n_[a-z0-9]+$', patternName: 'note id');
}
```

Add `part '<file>.g.dart';` to the library, give each class an annotation, and point a `static const contract` to
the generated value. The dartdoc of each field becomes its description in the OpenAPI document:

<!-- sample: ../samples/lib/guides/generated_contracts.dart#body -->
```dart
/// The body of a request that makes a note.
@IncomingBody(name: 'IncomingCreateNoteBody')
final class IncomingCreateNoteBody with _$IncomingCreateNoteBodyMembers {
  /// Makes the body.
  const IncomingCreateNoteBody({required this.title, this.colour = NoteColour.yellow, this.pinned});

  /// The title of the note.
  @Rule(NoteRules.title)
  final String title;

  /// The colour of the note. If the key is not there, the note is yellow.
  @Default(NoteColour.yellow)
  final NoteColour colour;

  /// Whether the note stays at the top. The key can be absent.
  final bool? pinned;

  /// The contract of the body.
  static const contract = _$IncomingCreateNoteBodyContract;
}
```

Then run the generator in the package:

```sh
dart run build_runner build
```

Use `dart run build_runner watch` while you write contracts. Commit the `.g.dart` files with the code, so that a
user of the contracts package does not run the generator.

## The annotations

| Annotation | On | What the generator writes |
|---|---|---|
| `@IncomingRequest(name:, body:)` | A class | A `RequestContract`, and the `toRequest` of a client. `body` is a `BodyRule`: `none`, `optional` or `required` |
| `@IncomingBody(name:, strict:)` | A class | A `Contract` for a body. If `strict` is `true`, an unknown key is `UnknownField` |
| `@OutgoingContract(name:)` | A class | A `Contract` for a response or an event. Each key is in the Data, also a `null` value |
| `@RowContract(name:, table:)` | A class | A flat `Contract` for one row of a table. An unknown column is not an issue |
| `@UnionContract(discriminator:)` and `@Variant('type')` | A `sealed` class and its subclasses | A `Union` rule |
| `@IssueCode(code, status:)` | An `IssueKind` class | Its `info` and its `fromParams`, so that a [Dart client](../clients/dart-client.md#handle-the-issues-of-your-domain) reads it back |
| `@Path`, `@Query`, `@Header`, `@CookieParam`, `@Body` | A field of a request | The part of the request that the field comes from |
| `@Rule(rule)` | A field | The `const` rule of the field, in place of the rule of its Dart type |
| `@WireKey('key')` | A field | The key in the Data, if it is not the name of the field |
| `@WireName('name')` | An enum value | The text in the Data, if it is not the name of the value |
| `@Default(value)` | An incoming field | The value if the key is not there |
| `@Present()` | A nullable incoming field | The key must be there, but its value can be `null` |
| `@Check(function)` | A class | A rule across fields, after each field parsed |
| `@Together([fields])` | An `@IncomingBody` class | A group of fields that a client sends all together or not at all |
| `@Sensitive()` | A field | The logs, the traces and `toString` do not show the value |
| `@Since('version')` | A field | The first API version that has the field |

A field with no `@Rule` gets the rule of its Dart type: `TextRule`, `Integer`, `Number`, `Flag`, `Timestamp`,
`Bytes`, `Choice` for an enum, `Many` for a list or a set, `MapOf` for a map, and the `contract` of an annotated
class. A nullable field can be absent. The [package README](../../packages/cadence_contract_gen/README.md) has the
full table.

An enum gets its wire names from `@WireName`:

<!-- sample: ../samples/lib/guides/generated_contracts.dart#enum -->
```dart
/// The colour of a note.
enum NoteColour {
  /// The default colour. Its text in the Data is `light_yellow`.
  @WireName('light_yellow')
  yellow,

  /// A blue note.
  blue,
}
```

A request puts each field in its part. A body field is an annotated class:

<!-- sample: ../samples/lib/guides/generated_contracts.dart#request -->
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

An endpoint that reads only a body, for example a create endpoint, needs no `@IncomingRequest` class. Give the
contract of the `@IncomingBody` class to `RequestContract.body`. The body is required, and the value of the request
is the body, so the handler reads `incoming.title`:

<!-- sample: ../samples/lib/guides/generated_contracts.dart#body-only -->
```dart
/// The request of an endpoint that reads only a body. Its value is the body, an `IncomingCreateNoteBody`.
const incomingCreateInboxNote = RequestContract.body(IncomingCreateNoteBody.contract, name: 'IncomingCreateInboxNote');
```

A response uses `@WireKey` for a key that is not the name of the field:

<!-- sample: ../samples/lib/guides/generated_contracts.dart#outgoing -->
```dart
/// A note in a response.
@OutgoingContract(name: 'OutgoingNote')
final class OutgoingNote with _$OutgoingNoteMembers {
  /// Makes the note.
  const OutgoingNote({required this.id, required this.title, required this.colour, required this.createdAt});

  /// The public id of the note.
  @Rule(NoteRules.id)
  final String id;

  /// The title of the note.
  @Rule(NoteRules.title)
  final String title;

  /// The colour of the note.
  final NoteColour colour;

  /// The time when the service made the note.
  @WireKey('created_at')
  final DateTime createdAt;

  /// The contract of the note.
  static const contract = _$OutgoingNoteContract;
}
```

## A PATCH body

A field of the type `Patch<T>` reads a key of a JSON merge patch. A missing key is `Patch.absent()`, and a value is
`Patch.set(value)`. If the type of the value is nullable, for example `Patch<String?>`, a `null` is `Patch.cleared()`.
Else a `null` is the issue `cadence.null_not_allowed`. `@Together` gives a group of fields that come together:

<!-- sample: ../samples/lib/guides/generated_contracts.dart#patch -->
```dart
/// A change to a note, as a JSON merge patch. The latitude and the longitude come together.
@IncomingBody(name: 'IncomingNoteChange')
@Together(['latitude', 'longitude'])
final class IncomingNoteChange with _$IncomingNoteChangeMembers {
  /// Makes the change. Each field is absent if you do not give it.
  const IncomingNoteChange({
    this.title = const Patch.absent(),
    this.colour = const Patch.absent(),
    this.latitude = const Patch.absent(),
    this.longitude = const Patch.absent(),
  });

  /// The new title. A note must have a title, so `null` is an issue.
  @Rule(NoteRules.title)
  final Patch<String> title;

  /// The new colour. `null` clears it.
  final Patch<NoteColour?> colour;

  /// The new latitude. `null` clears it.
  @Rule(Number(min: -90, max: 90))
  final Patch<double?> latitude;

  /// The new longitude. `null` clears it.
  @Rule(Number(min: -180, max: 180))
  final Patch<double?> longitude;

  /// The contract of the change.
  static const contract = _$IncomingNoteChangeContract;
}
```

The generator writes `ObjectReader.patch` for each field and `ObjectReader.together` for each group. The Data of a
change has only the keys that it changes. A `Patch` field is only for an `@IncomingBody` class or a variant of an
incoming union. The [contracts](../concepts/contracts.md#a-patch-request) page tells how the endpoint reads the body.

## What is generated and what you write

| You write | The generator writes |
|---|---|
| The class, its fields and its constructor | The `Contract` or the `RequestContract`, with the name of the annotation |
| The `const` rules, and `@Rule` on a field | The reader: one `ObjectReader` call for each field, with `required`, `optional`, `nullable` or `withDefault` |
| The dartdoc of each field | A `Described` rule with the dartdoc, for the OpenAPI document and the snapshots |
| `static const contract = _$<Name>Contract;` | `toData`, with the wire keys and the wire names |
| `with _$<Name>Members`, if you want them | `==`, `hashCode`, `toString` and `copyWith` |
| The `Endpoint` and the handler | The `toRequest` function, which a client uses to send the request |

The members mixin is optional. A class that writes its own `==` does not mix it in.

The generator collects each problem of each class, for example a field with no rule for its type, or a `@Rule` that
gives a different type than the field. It writes no file for a library with a problem, and `build_runner` shows
every problem at once.

## Issues and statuses

A generated contract gives the same issues as a hand-written contract. Each issue of each field comes at once:

| Data | Issue |
|---|---|
| A required key is not there | `cadence.required` |
| A value of the wrong type, for example `?dry_run=maybe` | `cadence.type_mismatch` |
| A text that is too short or too long | `cadence.too_small`, `cadence.too_large` |
| A text that is not a wire name of the enum | `cadence.not_one_of` |
| An unknown key in a strict body | `cadence.unknown_field` |

The [issue kinds](../reference/issues.md) give the status of each kind, and
[the status](../concepts/checked-and-issues.md#the-status) tells how the engine chooses the status of the response.

## Tests

Keep a hand-written twin of a contract when you want to see what the generator writes, or when you move a contract
to the generator. A test compares the Data and the description of both:

<!-- sample: ../samples/test/generated_contracts_test.dart#test -->
```dart
test('the generated contract and the hand-written twin give the same Data and the same description', () {
  final generated = OutgoingNote(id: 'n_1', title: 'Milk', colour: .yellow, createdAt: createdAt);
  final twin = HandWrittenNote(id: 'n_1', title: 'Milk', colour: .yellow, createdAt: createdAt);
  expect(OutgoingNote.contract.toData(generated), HandWrittenNote.contract.toData(twin));
  expect(OutgoingNote.contract.schema.describe(), HandWrittenNote.contract.schema.describe());
});
```

The [contract tests](../testing/contracts.md) compare the description of each contract with a snapshot. A change
to the generated code that changes the API makes that test fail.

## Limits

- An outgoing contract writes each key, also a key with the value `null`. To leave out a `null` key, write the
  contract by hand.
- A body that the handler reads into a `String` or a record, and a request that uses `r.page`, stay hand-written.
- The lint `prefer_generated_contracts` shows a hand-written contract as info. Its quick fix converts a
  `RequestContract` into an annotated class. Turn the lint off for a contract that you keep by hand.
