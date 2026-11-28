# API versions and deprecation

How a cadence API changes without breaking its clients: versions of the whole API, endpoints and contracts that
change between versions, and the headers that tell a client about a deprecation and a sunset. This page describes
cadence 0.1, a pre-release.

## The idea

- An **API version** is a version of the whole API: a major number such as `2` (`ApiVersion.major`), or a date
  (`ApiVersion.dated`). A request has one version, and each of its endpoints and contracts follows it.
- The **version policy** of the app lists the versions with their dates, where a request gives its version, and
  what to do when it gives none.
- A **deprecated** version or field still works, and each response says so in headers.
- A **sunset** is the date after which a version stops. After it, a request for the version gets 410.

An app starts with `VersionPolicy.single()`: one version, `1`, and no headers. Add a policy when you need a second
version. A request with no version continues to get version 1.

## The policy

<!-- sample: lib/concepts/versions.dart#policy -->
```dart
/// The versions of the notes API. Version 1 is deprecated, and goes away on 2027-04-01.
final notesVersions = VersionPolicy(
  scheme: .major,
  versions: [
    VersionInfo(
      const ApiVersion.major(1),
      released: DateTime.utc(2026),
      deprecated: DateTime.utc(2026, 10),
      sunset: DateTime.utc(2027, 4),
      migrationGuide: Uri.parse('https://example.com/notes/v2'),
    ),
    VersionInfo(const ApiVersion.major(2), released: DateTime.utc(2026, 10)),
  ],
);
```

| Setting | Values | Default |
|---|---|---|
| `scheme` | `VersionScheme.major` or `VersionScheme.dated` | |
| `versions` | `VersionInfo(version, released:, deprecated:, sunset:, migrationGuide:)` for each version | |
| `sources` | `VersionSource.path()` (`/v2/...`), `.header(name)`, `.query(name)`, `.mediaTypeParam()`, `.vendorMediaType()` | The path, then the header `api-version` |
| `whenMissing` | `MissingVersion.use(version)`, `.required()`, `.latest()`, `.resolve(function)` | Version 1 |
| `echoHeader` | The header that gives the version in each response, or `null` | `api-version` |

With the scheme `dated`, a request for a date gets the latest version on or before that date.

## Endpoints and contracts in a version

An endpoint is in every version by default. `versions: Versions.from(ApiVersion.major(2))` adds an endpoint in
version 2, and `Versions.range(from:, until:)` removes it after a version. Two routes with the same method and path
must not have versions in common, and each endpoint name is used one time.

When the response of an endpoint changes, give a contract for each version with `ResponseSpec.byVersion`. The
handler reads `ctx.version`:

<!-- sample: lib/concepts/versions.dart#endpoints -->
```dart
/// `GET /notes/:noteId`: the text only in version 1, and the id, the text and the tags from version 2.
const getVersionedNote = Endpoint<String>.get(
  '/notes/:noteId',
  name: 'GetNote',
  incoming: RequestContract<String>(name: 'IncomingGetNote', read: readNoteId),
  responses: {
    200: ResponseSpec.byVersion([
      (ApiVersion.major(1), Note.contract),
      (ApiVersion.major(2), OutgoingNote.contract),
    ]),
  },
  issues: {NotFound.info},
  authentication: .none,
);

/// Gives the note in the contract of the version of the request.
final class GetVersionedNoteHandler extends ActionHandler<String> {
  /// Makes the handler.
  const GetVersionedNoteHandler(this.notes);

  /// The store of the notes.
  final NoteStore notes;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (notes.notes[incoming]) {
    null => Reply.fail(NotFound('note', id: incoming)),
    final note when ctx.version < const ApiVersion.major(2) => Reply.ok(Note.contract.of(note)),
    final note => Reply.ok(OutgoingNote.contract.of(OutgoingNote(id: incoming, text: note.text, tags: const []))),
  };
}
```

When a request changes, `RequestContract.upgrade` reads the old form and gives the new form, so one handler serves
both versions.

<!-- sample: lib/concepts/versions.dart#app -->
```dart
/// Builds the app with the versions of `GetNote`. The [clock] decides if version 1 is retired.
Checked<SimpleApp<NotesDeps>> buildVersionedNotesApp(NotesDeps root, {Clock clock = const Clock.system()}) => App.build(
  routes: [Route.of(getVersionedNote, (deps) => GetVersionedNoteHandler(deps.notes))],
  root: root,
  work: const UnitOfWork.none(reason: 'the notes are in memory'),
  versions: notesVersions,
  clock: clock,
);
```

## What a client sees

At 2026-12-09, with the sample:

| Request | Status | Response |
|---|---|---|
| `GET /v1/notes/nte_1` | 200 | `{"text": "Buy milk"}`, with `api-version: 1`, `Deprecation`, `Sunset` and `Link` |
| `GET /v2/notes/nte_1` | 200 | `{"id": "nte_1", "text": "Buy milk", "tags": []}`, with `api-version: 2` |
| `GET /notes/nte_1` with `api-version: 2` | 200 | The same as `/v2` |
| `GET /notes/nte_1` | 200 | Version 1, from `whenMissing` |
| `GET /v3/notes/nte_1` | 400 | `cadence.unsupported_version` at `/path`, with the versions that the app has |

After 2027-04-01, `GET /v1/notes/nte_1` gives 410 with `cadence.version_retired`, and the `Link` to the migration
guide. Version 2 continues. The test of the sample sets the time with a clock: give the app a `Clock` and do not
read `DateTime.now` in your code.

The deprecation headers:

```http
Deprecation: @1790812800
Sunset: Thu, 01 Apr 2027 00:00:00 GMT
Link: <https://example.com/notes/v2>; rel="deprecation"
```

`Deprecation` (RFC 9745) is the time of the deprecation in seconds since the epoch. `Sunset` (RFC 8594) is an HTTP
date. A path or a query source adds nothing to `Vary`, because the URI is in the key of each cache; a header source
adds its name.

## Deprecated fields

A field can go away without a new version. `DeprecatedField` marks it:

```dart
static const name = DeprecatedField(TextRule(maxLength: 200), since: '2026-12', sunset: '2027-06-01');
```

The field still accepts its values. A request that uses it gets the same `Deprecation` and `Sunset` headers, the
trace gets the note `deprecated_used`, and the OpenAPI document marks the field as deprecated. The note has the
pointer of the field, and also `fieldPattern`, with `*` for each list index and map key. The metric
`cadence.deprecated_used` uses `fieldPattern`, so a client cannot add a series with new keys.

## Safe changes

A contract snapshot for each version, `test/contracts/v<version>.snapshot.json`, keeps each version honest. After
the `released` date of a version, its snapshot is frozen: a breaking change to it fails the test, also with
`CADENCE_ACCEPT_BREAKING=1`. To make the change, add a version.

## How it fits

- [The request flow](request-flow.md): the node `resolve_version` in the system phase.
- [Contracts, rules and schemas](contracts.md): the snapshots of the contracts.
- [Endpoints, routes and handlers](handlers.md): `ctx.version` and the endpoint fields.

## Where to use it

- The [clients](../clients/README.md) section covers the safe changes of a shared contract.
- The [testing](../testing/README.md) section runs a test for each version with `forEachVersion`.

