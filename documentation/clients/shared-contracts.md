# Shared contracts and safe changes

Share one contracts package between the service and its Dart clients, and change it without a break: know which
changes are safe, and let the tests find the others.

## When to use it

| You want | Use |
|---|---|
| Dart clients that parse with the rules of the server | A `_contracts` package that the service and the clients depend on |
| To know whether a change breaks a client | The contract snapshots and `cadence diff` |
| A change that breaks the shape | A new API version, or a deprecated field |

## Setup

The contracts package holds what a client needs, and nothing more:

```text
notes_contracts/          the package that clients depend on
  lib/
    notes/fetch_note.dart     request contract, endpoint, issue kinds
    notes/note.dart           outgoing contract
notes_service/            the package that runs on the server
  lib/
    notes/fetch_note_handler.dart
    notes/note_store.dart     rows and stores: never in the contracts package
```

| In the contracts package | In the service package |
|---|---|
| Request contracts, with `toRequest` for the clients | Handlers, stores and the rows of the stores |
| Outgoing contracts and their `ResponseSpec` | Transformers from the internal model to the outgoing contracts |
| `Endpoint` constants | Routes, interceptors and `App.build` |
| The `DomainIssue` kinds, with `fromParams` | Effects, jobs and their handlers |

The contracts package depends on `cadence_contract` only. It never imports the service package, `cadence` or
`dart:io`, so a Flutter app can depend on it. `dart run tool/check_imports.dart` checks this rule in the cadence
repository, and a service can copy the check.

The client reads each response with the contract of the server. Before the server encodes a response, it checks
the value with the same contract, so each response that the server sends is one that the client can read.

## Safe changes

The contract snapshot of each version is in `test/contracts/v<version>.snapshot.json`. A test compares it with the
contracts, and `cadence diff <git-ref>` compares it with a git reference. The diff marks each change:

| Change | Breaking | Why |
|---|---|---|
| A new endpoint, or a new response | No | An old client does not call it |
| A new outgoing field | No | The client ignores the fields that its contract does not read |
| A new incoming field that is not required | No | An old client does not send it |
| Fewer issue codes, or more headers | No | An old client handles more than it gets |
| A wider incoming bound, or a tighter outgoing bound | No | Each old value still passes |
| A new description or example | No | Documentation only |
| A removed endpoint, response, header or outgoing field | Yes | An old client needs it |
| A new required incoming field | Yes | An old client does not send it |
| A tighter incoming bound, or a wider outgoing bound | Yes | An old value fails, or the client gets a value that it refuses |
| A new issue code in a response | Yes | An old client does not know it. It gets an `UnknownIssue` |
| A changed method or path | Yes | An old client calls the old route |
| A change that the diff cannot classify | Yes | The diff cannot show that it is safe |

A new outgoing field is safe because the client ignores the fields that it does not read:

<!-- sample: ../samples/lib/clients/compatibility.dart#newer -->
```dart
/// The next release of the server adds the field `pinned` to a note. The clients that use `Note` still work.
final class PinnedNote {
  /// Makes a note.
  const PinnedNote(this.text, {this.pinned = false});

  /// The text.
  final String text;

  /// Whether the note stays at the top of the list.
  final bool pinned;

  /// The contract of the newer response.
  static const contract = Contract<PinnedNote>(name: 'Note', schema: ObjectRule(_read), toData: _toData);

  static Checked<PinnedNote> _read(ObjectReader f) {
    final text = f.required('text', const TextRule());
    final pinned = f.required('pinned', const Flag());
    return f.build(() => PinnedNote(text.value, pinned: pinned.value));
  }

  static Object? _toData(PinnedNote note) => {'text': note.text, 'pinned': note.pinned};
}

/// `GET /notes/:noteId` in the next release: the same route, with one more field in the response.
const fetchPinnedNote = Endpoint<IncomingFetchNote>.get(
  '/notes/:noteId',
  name: 'FetchNote',
  incoming: IncomingFetchNote.contract,
  authentication: .none,
  responses: {
    200: ResponseSpec.of(PinnedNote.contract, headers: {'etag'}),
  },
  issues: {NotFound.info},
);
```

<!-- sample: ../samples/test/clients_compatibility_test.dart#test -->
```dart
test('a client of the last release reads the response of the next release', () async {
  final newer = MkApp<Map<String, Note>>(
    routes: newerRoutes,
    deps: {'nte_1': const Note('Buy milk')},
    work: const UnitOfWork.none(reason: 'the notes are in memory'),
  );
  final client = notesClient(Uri.parse('https://notes.test'), newer.wire);
  expect(await loadNote(client, 'nte_1'), isA<NoteLoaded>().having((v) => v.note.text, 'text', 'Buy milk'));
});

test('the diff of the snapshots agrees: a new outgoing field is not breaking', () {
  Map<String, Object?> snapshot(Iterable<Route<Object?, Object?>> routes) =>
      jsonDecode(contractSnapshot(routes)) as Map<String, Object?>;
  final last = snapshot([Route.of(fetchNote, (_) => throw UnimplementedError())]);
  final next = snapshot(newerRoutes);

  final diff = ContractDiff.of(last, next);
  expect(diff.isBreaking, isFalse);
  expect(diff.nonBreaking.map((change) => change.reason), contains('a new outgoing field'));
});
```

A client of another language must also ignore the fields that it does not know. Tell the authors of those clients.

## Breaking changes

| You want | Do this |
|---|---|
| A new shape of a response | Release a new API version. Keep the old contract as a frozen copy, and select it with `ResponseSpec.byVersion`. See [versions](../concepts/versions.md) |
| A new shape of a request | A request contract for each version that gives the same value to the handler, with `RequestContract.upgrade` |
| To remove a field later | Mark it with `DeprecatedField` and a `sunset`. The clients get `Deprecation` and `Sunset` headers |
| To remove an endpoint | Close its range of versions with `Versions.range(from:, until:)` |

After the `released` date of a version, its snapshot is frozen. A breaking change to it fails the test, also with
`CADENCE_ACCEPT_BREAKING=1`.

## Versions of the contracts package

Give the contracts package a version of its own, and follow semver:

- A safe change is a minor or a patch version of the package. An old client still works with the new server.
- A new API version of the service is a new contract class in the package, not a new package. A client changes
  its `api-version` when it is ready.
- Release the server before the clients that need its new fields or endpoints.

## Tests

- `expectContractSnapshots(routes, versions:)` compares the contracts with the snapshots. See
  [contract snapshots](../testing/contracts.md#snapshots).
- `expectRoundTrip` checks that each contract reads its own Data.
- A client test through `mkApp.wire` runs the client against the real handlers. See the
  [Dart client](dart-client.md#tests).

## Limits

- The diff sees the shape only. A change of behaviour with the same shape, for example a new meaning of a status,
  needs a new version or a note in the changelog.
- A new value of an `enum` in a response is breaking: an old client refuses it. Add the value in a new API
  version.
