# Contract tests and snapshots

Check that each contract gives its Data back through each codec, that it refuses each wrong input with the correct
issue, and that a change to the API does not break a client. This page describes cadence 0.1, a pre-release.

## When to use it

| The question | Use |
|---|---|
| Does a value survive the encoding and the parse, in each codec? | `expectRoundTrip` |
| Does a rule refuse each wrong input, with the correct issue? | `expectInvalidInputs` |
| Do the rules, `toData` and the wrong inputs of a contract all agree? | `expectRulesAgree` |
| Do I need correct values for a test or a client, with no test framework? | `contract.samples` |
| Does a property hold for each value that a rule accepts? | `Glados(contract.arbitrary)` |
| Did a change break a client? | `expectContractSnapshots` and `ContractDiff` |
| Does each version, and each codec, give the correct answer? | `forEachVersion` and `forEachCodec` |

## Round trips and wrong inputs

<!-- sample: ../samples/test/testing_contracts_test.dart#round-trip -->
```dart
test('a note gives the same Data back, through JSON and CBOR', () {
  expectRoundTrip(
    OutgoingNote.contract,
    [
      const OutgoingNote(id: 'nte_1', text: 'Buy milk', tags: ['home']),
    ],
    codecs: const [JsonCodec(), CborCodec()],
    arbitrary: 50, // Also 50 generated notes.
  );
});

test('the body of a new note refuses each wrong input with the correct issue', () {
  expectInvalidInputs(IncomingNoteBody.schema, count: 200);
});

Glados(OutgoingNote.contract.arbitrary).test('a generated note has a text that is not empty', (note) {
  expect(note.text, isNotEmpty);
});
```

`expectRoundTrip` makes the Data of each sample, parses it, and makes the Data again. The two must be equal. It
then sends the Data through the bytes of each codec. Give `equals:` to compare the values too, and `arbitrary:` to
add generated samples. The check does not stop at the first failure: the message lists each sample that failed.

`expectInvalidInputs` makes correct Data, changes one value, and checks that the rule gives exactly the issue of the
change:

| Change | Issue |
|---|---|
| A value of a different type | `TypeMismatch` |
| A required field removed, or `null` in a field that is not nullable | `Required`, `NullNotAllowed` |
| An unknown field in a strict object | `UnknownField` |
| A value out of its limits | `TooSmall`, `TooLarge` |
| A text that is not a choice | `NotOneOf` |
| A text without its format | `InvalidFormat` |
| One key of a `together` group removed, or `null` in one nullable key of the group | `Inconsistent` |

`schema.arbitrary`, `contract.arbitrary` and `arbitraryOf(schema, context:)` give a generator of correct values for
`glados`, which `cadence_test` exports. `arbitraryData(description)` gives the Data that a description accepts, and
`arbitraryInvalid(schema)` gives the wrong inputs with their issues. A `Lazy` rule describes its shape, so a
recursive rule needs nothing more. Give `shapes` only for a description that has a `ref` with no shape.

The samples of a `PATCH` body give each field of the type `Patch` as absent, as set, and as `null` if the field can
be cleared. A `together` group comes whole: all its keys or none, and all `null` or all with values.

## Rules that agree with their samples

<!-- sample: ../samples/test/testing_contracts_test.dart#rules-agree -->
```dart
test('the rules of a note agree with its samples', () {
  expectRulesAgree(OutgoingNote.contract, runs: 200, seed: 7);
});

test('a sample gives Data for a test or a client', () {
  final notes = OutgoingNote.contract.samples(count: 3, seed: 1).valueOrNull!;
  expect(notes, hasLength(3));
});
```

`expectRulesAgree` checks a contract in three parts, with the same samples on each run:

1. It makes correct samples from the rules, and each one must parse.
2. The `toData` of each sample must give Data that the rules accept, and a second round must give the same Data.
3. It makes wrong samples, as `expectInvalidInputs` does, and each one must give exactly its issue.

The check does not stop at the first problem. The message gives the seed, and each sample with its issues. If a
rule has a test that the description does not show, for example `refine`, the samples that the test refuses are
made again. If the sampler cannot make a value, for example for a text with a `pattern` and no examples, the
message gives the path of the rule: give examples to the rule.

`contract.samples(count:, seed:)` and `schema.samples` are in `cadence_contract`, and need no test framework. A mock
server or a client can use them. `Sampler` gives the Data of a description. A rule that the sampler cannot sample
gives the issue `NoSample` at its path, so a sample is never a value that the rules refuse.

`cadence check --samples` runs the same check on each contract of a response of the app, and makes a sample
request for each endpoint, with no test to write.

## Snapshots

<!-- sample: ../samples/test/testing_contracts_test.dart#snapshots -->
```dart
final routes = [Route.of(getVersionedNote, (NotesDeps deps) => GetVersionedNoteHandler(deps.notes))];

test('the contracts of each version agree with the snapshots in test/contracts', () {
  expectContractSnapshots(routes, versions: notesVersions);
});

test('a new field in a response is not breaking, but a removed field is', () {
  Map<String, Object?> snapshot() => jsonDecode(contractSnapshot(routes)) as Map<String, Object?>;
  Map<String, Object?> fieldsOf(Map<String, Object?> s) =>
      (((((s['GetNote']! as Map)['responses']! as Map)['200']! as Map)['body']! as Map)['children']!
          as Map<String, Object?>);

  final added = snapshot();
  fieldsOf(added)['pinned'] = {'type': 'boolean'};
  expect(ContractDiff.of(snapshot(), added).isBreaking, isFalse);

  final removed = snapshot();
  fieldsOf(removed).remove('text');
  expect(ContractDiff.of(snapshot(), removed).breaking.single.pointer, '/GetNote/responses/200/body/children/text');
});
```

`expectContractSnapshots` writes the description of each endpoint, for each version, to
`test/contracts/v<N>.snapshot.json`, and compares it with the file that you committed:

1. If the file is not there, the check writes it and fails. Examine the file, then commit it.
2. If each change is safe, the check writes the new file. Commit it.
3. If a change is breaking, the test fails, and the message gives the pointer and the reason of each change.
4. To accept a breaking change of a version that is not released, set `CADENCE_ACCEPT_BREAKING=1`. A released
   version is frozen: add a version instead.

| Change | Breaking |
|---|---|
| A new endpoint, a new response, a new outgoing field, a new optional incoming part | No |
| Fewer issue codes, more headers, a new description or example | No |
| A removed endpoint, response, field or header, a new required incoming part | Yes |
| A changed method or path, a new issue code | Yes |
| A change that the diff cannot classify | Yes |

In a service, test the app that runs: `expectAppSnapshots(app)` reads the routes, the versions, the effects and the
namespace from the built app, the same as `cadence check`. Thus the test and `cadence check` agree on the codes:

```dart
expectAppSnapshots(expectPass(buildMyNotesApp(toolingRoot())));
```

If you call `expectContractSnapshots` with the routes, give the `namespace:` of `App.build`. If the snapshot differs
only by the namespace of its codes, the failure says so.

`contractSnapshot(routes, version:)` gives the text of one snapshot, and `ContractDiff.of(before, after)` sorts the
changes between two snapshots into `breaking` and `nonBreaking`. Give `effects:` to include the event contracts,
which the snapshot keeps under `eventsKey`.

## Versions and codecs

<!-- sample: ../samples/test/testing_contracts_test.dart#versions -->
```dart
final app = MkApp<NotesDeps>(
  routes: routes,
  dependencies: (notes: NoteStore({'nte_1': const Note('Buy milk')})),
  versions: notesVersions,
  codecs: CodecRegistry(const [JsonCodec(), CborCodec()], fallback: const JsonCodec()),
  work: const UnitOfWork.none(reason: 'the notes are in memory'),
);

forEachVersion(getVersionedNote, versions: notesVersions, (version, versioned) async {
  final res = await app.send(versioned(MkRequest.get('/notes/nte_1')));
  expect(res, allOf(hasStatus(200), hasData(containsPair('text', 'Buy milk'))));
});

forEachCodec(['application/json', 'application/cbor'], (accept) {
  test('the same Data in each codec', () async {
    final res = await app.send(MkRequest.get('/notes/nte_1').accept(accept));
    expect(res, hasData(containsPair('text', 'Buy milk')));
  });
});
```

`forEachVersion` adds one test for each version that the endpoint serves, and for each source of the version, for
example the path and the header. A retired version gets `410`, so it has no test. `forEachCodec` adds one group for
each media type. Compare the Data with `hasData`, not the bytes.

## Limits

- A rule with its own test, for example `Refine`, can refuse more values than the generator knows.
- `MkResponse` does not read a CBOR sequence yet.

