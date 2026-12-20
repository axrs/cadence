# The Dart client through cadence_treble

Call a cadence service from Dart with the same contracts as the server. The client checks nothing twice, never
throws, and gives each outcome as a value: a documented success, a problem with typed issues, or no answer.

## When to use it

| You want | Use |
|---|---|
| A Dart or Flutter client of your own service | `CadenceClient` from `cadence_treble`, and your `_contracts` package |
| A client of another API, with no cadence contracts | [treble](https://pub.dev/packages/treble) alone |
| A client in another language | The [OpenAPI document](openapi.md) and a generator of your choice |

## Setup

The client depends on the contracts package of the service, the bridge and treble. It never depends on the
service package:

```yaml
dependencies:
  notes_contracts: ^1.0.0
  cadence_contract: ^1.0.0
  cadence_treble: ^1.0.0
  treble: ^1.0.0
```

Import treble with a prefix, because treble and cadence have types with the same names, for example `Headers`.

The contracts are the ones of the server. A request contract with a `toRequest` function lets the client make
the request:

<!-- sample: ../samples/lib/clients/notes_contracts.dart#contracts -->
```dart
/// The request to read one note. The `toRequest` function lets a client make the request from the same contract.
final class IncomingFetchNote {
  /// Makes the request for the note [noteId].
  const IncomingFetchNote(this.noteId);

  /// The id of the note.
  final String noteId;

  static Checked<IncomingFetchNote> _read(RequestReader r) {
    final noteId = r.path('noteId', const TextRule(minLength: 1));
    return r.build(() => IncomingFetchNote(noteId.value));
  }

  static ClientRequestParts _toRequest(IncomingFetchNote v) => ClientRequestParts(path: {'noteId': v.noteId});

  /// The contract of the request.
  static const contract = RequestContract<IncomingFetchNote>(
    name: 'IncomingFetchNote',
    read: _read,
    toRequest: _toRequest,
  );
}

/// The request to make a note.
final class IncomingCreateNote {
  /// Makes the request for the [note].
  const IncomingCreateNote(this.note);

  /// The new note.
  final Note note;

  static Checked<IncomingCreateNote> _read(RequestReader r) {
    final note = r.body(Note.contract.schema);
    return r.build(() => IncomingCreateNote(note.value));
  }

  static ClientRequestParts _toRequest(IncomingCreateNote v) => ClientRequestParts(body: Note.contract.toData(v.note));

  /// The contract of the request.
  static const contract = RequestContract<IncomingCreateNote>(
    name: 'IncomingCreateNote',
    read: _read,
    toRequest: _toRequest,
    body: .required,
  );
}

/// `GET /notes/:noteId`: `200` with the note, or `404`.
const fetchNote = Endpoint<IncomingFetchNote>.get(
  '/notes/:noteId',
  name: 'FetchNote',
  incoming: IncomingFetchNote.contract,
  authentication: .none,
  responses: {
    200: ResponseSpec.of(Note.contract, headers: {'etag'}),
  },
  issues: {NotFound.info},
);

/// `POST /notes`: `201` with the note, or `409` if another note has the same text or the notebook is full.
const createNote = Endpoint<IncomingCreateNote>.post(
  '/notes',
  name: 'CreateNote',
  incoming: IncomingCreateNote.contract,
  authentication: .required,
  idempotency: Idempotency.required(),
  responses: {
    201: ResponseSpec.of(Note.contract, headers: {'location'}, name: 'NoteCreated'),
  },
  issues: {TextTaken.info, NotebookFull.info},
);
```

Make one client for each API:

<!-- sample: ../samples/lib/clients/notes_client.dart#client -->
```dart
/// The kinds that each call can give: the kinds of cadence, and the kind that an interceptor of the server gives.
///
/// A call also knows the kinds that its endpoint declares.
final notesIssues = IssueCatalog.standard().withDomain([AppTooOld.info]);

/// The client of the notes API at [base]. The [wire] sends the requests, for example a wire of treble.
CadenceClient notesClient(Uri base, treble.Wire wire) => CadenceClient(
  api: treble.Api(base: base, wire: wire),
  issues: notesIssues,
);
```

The `IssueCatalog` reads each issue of a problem back into its kind. A call already knows the kinds of cadence and the
kinds that its endpoint declares, so add only a kind that no endpoint declares. See
[Handle the issues of your domain](#handle-the-issues-of-your-domain).

If the API has a namespace (`App.build(namespace: 'notes')`), its problems have `notes.not_found` in place
of `cadence.not_found`. Give the same namespace to the catalog: `IssueCatalog.standard(namespace: 'notes')`. A
code of the catalog that the server does not send becomes an `UnknownIssue`.

## Options

| `CadenceClient` option | Default | What it does |
|---|---|---|
| `api` | None | The treble `Api`: the base URL, the wire, the headers and the timeouts |
| `codecs` | JSON | The codecs of the bodies. The first one that can encode a media type of the `consumes` of the endpoint encodes the request. If the endpoint has no `consumes`, the first one that can encode does. The `codec` of a call overrides it. A text-only codec, such as `XmlCodec`, gives texts; the client reads its numbers and booleans from the text, as the server does |
| `issues` | `IssueCatalog.standard()` | The kinds that each call knows, with the kinds of its endpoint. Add a kind that no endpoint declares with `withDomain` |
| `retry` | `ClientRetry.standard()` | When the client sends a request again. `ClientRetry.none()` sends it one time |
| `apiVersion` | None | The value of the `api-version` header |
| `onDeprecation` | None | A function that the client calls for each response with `Deprecation` or `Sunset` |
| `onUnauthorized` | None | A function that the client calls one time after a `401`. If it gives `true`, the client sends the request again |

To log the requests, give the `Api` a treble `VerboseWire`. It shows the body of a request as its media type and its
Data, for example `<application/json> {email: a@shop.test, password: <hidden>}`. The value of each field of
`VerboseWire.defaultHiddenFields` is hidden at each depth. A custom `hiddenFields` of the wire does not apply to the
body.

## Three outcomes

`endpoint(client, incoming)` gives a `Future<treble.Result<EndpointResponse>>`. It never throws:

| Outcome | Type | Meaning |
|---|---|---|
| A documented success | `Ok(Answered(body:))` or `Ok(NoBody())` | The contract of the status already read the body |
| A problem | `Ok(ProblemResponse(status:, issues:))` | Each status of 400 or more. The server decided, and the issues tell what |
| No answer that the client can use | `Err(failure)` | A timeout, a connection failure, or an `UnexpectedResponse`: a status that the endpoint does not document, or a body that its contract cannot read |

A `ProblemResponse` means that the server decided. An `Err` means that nothing was decided that the client can
trust: for a write, the change can have happened or not. A status of 400 or more with a body that is not a
problem, for example the HTML of a gateway, gives one `UnreadableProblem` issue.

<!-- sample: ../samples/lib/clients/notes_client.dart#read -->
```dart
/// What the screen of one note shows.
sealed class NoteView {
  /// Makes a view.
  const NoteView();
}

/// The note, with its `ETag` for the next request.
final class NoteLoaded extends NoteView {
  /// Makes the view of the [note].
  const NoteLoaded(this.note, this.etag);

  /// The note.
  final Note note;

  /// The `ETag` of the note, or `null`.
  final String? etag;
}

/// The note does not exist.
final class NoteMissing extends NoteView {
  /// Makes the view.
  const NoteMissing();
}

/// The server failed. The [reference] is the request id to give to support.
final class NoteFailed extends NoteView {
  /// Makes the view with the [reference].
  const NoteFailed(this.reference);

  /// The request id, or `null`.
  final String? reference;
}

/// The client got no answer that it can use, after the retries.
final class NoteOffline extends NoteView {
  /// Makes the view.
  const NoteOffline({required this.retryable});

  /// Whether a new attempt can succeed.
  final bool retryable;
}

/// Reads the note [noteId]. Each outcome is a value: the call never throws.
Future<NoteView> loadNote(CadenceClient client, String noteId) async {
  final result = await fetchNote(client, IncomingFetchNote(noteId));
  return switch (result) {
    treble.Ok(value: Answered(body: final Note note, :final meta)) => NoteLoaded(note, meta.etag),
    treble.Ok(value: ProblemResponse(status: 404)) => const NoteMissing(),
    treble.Ok(value: final response) => NoteFailed(response.meta.requestId),
    treble.Err(:final failure) => NoteOffline(retryable: failure.retryable),
  };
}
```

Each response has a `meta`: `requestId`, `apiVersion`, `replayed` (`Idempotent-Replayed`), `retryAfter`, `etag`,
`location` (resolved against the URL of the request), `deprecation` and `sunset`. Show the `requestId` to the
user after a `5xx`, so that support can find the trace.

## Typed responses

`Answered` needs a type test, because the generic type cannot know the contract of each status. The builder
`client_responses` of `cadence_contract_gen` writes a typed call for each endpoint, with one class for each documented
status. A `switch` on the result is exhaustive.

Turn the builder on in the client package, not in the contracts package. Name the endpoint libraries of the contracts
package in the option `endpoints` of the `build.yaml` of the client:

```yaml
targets:
  $default:
    builders:
      cadence_contract_gen:client_responses:
        enabled: true
        options:
          endpoints:
            - package:notes_contracts/notes_contracts.dart
```

Add `cadence_contract_gen` and `build_runner` to the `dev_dependencies` of the client, and run
`dart run build_runner build`. The builder writes `lib/notes_contracts.responses.g.dart` in the client. Thus only the
client depends on `cadence_treble`: the contracts package and the server that shares it depend only on
`cadence_contract`.

For `createNote`, the file has:

| Name | What it is |
|---|---|
| `createNoteTyped` | The typed call |
| `CreateNoteResponse` | The sealed type of the result |
| `NoteCreated` | The status `201`, with the `body` and the `location`. The name comes from the `name` of the `ResponseSpec`; with no name, it is `CreateNote201` |
| `CreateNoteProblem` | Each status of 400 or more, with the `problem` and its typed `issues` |
| `CreateNoteIssue` | The sealed type of an issue, with one class for each kind that the endpoint declares |

<!-- sample: ../samples/lib/clients/notes_client.dart#typed -->
```dart
/// Makes a note, and gives the issues of the form by their pointer, for example `/body/text`.
Future<Map<String, List<Issue>>> submitNote(CadenceClient client, String text) async {
  final result = await createNoteTyped(client, IncomingCreateNote(Note(text)));
  return switch (result) {
    treble.Ok(value: NoteCreated()) => const {},
    treble.Ok(value: CreateNoteProblem(:final problem)) => problem.issues.byField(),
    treble.Err() => {'': []},
  };
}
```

A status that the server adds stops each `switch` that does not handle it, when you update the contracts package. The
builder writes no call for an endpoint that is not `const`. For such an endpoint, write the sealed type, and make the
call with `endpoint.typed(on:, problem:)`.

## Handle the issues of your domain

A rule of your domain can refuse a correct request: another note has the same text, or the notebook is full. The server
gives such a refusal as a `DomainIssue` with a code and typed values. The client gets the same Dart class back, so it
can use the values and does not compare texts.

### 1. Declare the issues in the contracts package

Put each kind in the contracts package, and mark it with `@IssueCode`. The generator writes the `info` that the server
uses to write the issue and the client uses to read it:

<!-- sample: ../samples/lib/clients/notes_contracts.dart#issues -->
```dart
/// Another note has the same text. Clients get the code `notes.text_taken` with the text.
@IssueCode('notes.text_taken', status: 409)
final class TextTaken extends DomainIssue with _$TextTakenIssue {
  /// Makes the kind for the [text].
  const TextTaken(this.text);

  /// The public description of this kind. A client reads the kind back with it.
  static const info = _$TextTakenInfo;

  /// The text that another note has.
  final String text;
}

/// The notebook has no space for a new note.
@IssueCode('notes.notebook_full', status: 409)
final class NotebookFull extends DomainIssue with _$NotebookFullIssue {
  /// Makes the kind for the [limit].
  const NotebookFull(this.limit);

  /// The public description of this kind. A client reads the kind back with it.
  static const info = _$NotebookFullInfo;

  /// The maximum number of notes.
  final int limit;
}
```

Then name the kinds in the `issues` of the endpoint, as `createNote` does in [Setup](#setup). The server, the OpenAPI
document and the client all use this list.

### 2. Handle each issue

`CreateNoteProblem.issues` gives a `CreateNoteIssue` for each issue. The class name is the name of the endpoint and the
name of the kind. Each class has the `kind` with its values, and the `issue` with its pointer:

<!-- sample: ../samples/lib/clients/notes_client.dart#messages -->
```dart
/// Gives the text that the form shows for the [issue]. The switch has a case for each issue that `createNote` declares.
String messageOf(CreateNoteIssue issue) => switch (issue) {
  CreateNoteTextTaken(kind: TextTaken(:final text)) => 'You already have the note "$text".',
  CreateNoteNotebookFull(kind: NotebookFull(:final limit)) => 'The notebook is full. Its limit is $limit notes.',
  CreateNoteOtherIssue(issue: Issue(kind: AppTooOld())) => 'Update the app to save notes.',
  CreateNoteOtherIssue(:final issue) => 'The server refused the note (${issue.code}).',
};

/// Saves a note, and gives the text to show at each field, by its pointer. If the map is empty, the note is saved.
///
/// The key of a text for the full form is the empty text.
Future<Map<String, String>> saveNote(CadenceClient client, String text) async {
  final result = await createNoteTyped(client, IncomingCreateNote(Note(text)));
  return switch (result) {
    treble.Ok(value: NoteCreated()) => const {},
    treble.Ok(value: CreateNoteProblem(:final issues)) => {
      for (final typed in issues) typed.issue.pointer ?? '': messageOf(typed),
    },
    treble.Err() => const {'': 'The server gave no answer. Try again.'},
  };
}
```

- **A problem can have many issues.** Handle each one, not only the first.
- **The compiler finds a new issue.** When the endpoint declares one more kind, `messageOf` does not compile until it
  has a case for it.
- **`CreateNoteOtherIssue` is all the rest:** an incorrect field, a `401`, a `503`, or a code that a newer server added.
  Always show something for it.

A domain issue can also change what the app does. For example, open the existing note for a `TextTaken`, or offer a
larger plan for a `NotebookFull`.

### 3. Add the issues that no endpoint declares

An interceptor of the server can give an issue for each endpoint, so no endpoint declares it:

<!-- sample: ../samples/lib/clients/notes_contracts.dart#shared-issue -->
```dart
/// The app is too old. An interceptor of the server gives this kind for each endpoint.
@IssueCode('notes.app_too_old', status: 400)
final class AppTooOld extends DomainIssue with _$AppTooOldIssue {
  /// Makes the kind for the [minimum] version.
  const AppTooOld(this.minimum);

  /// The public description of this kind. A client reads the kind back with it.
  static const info = _$AppTooOldInfo;

  /// The oldest version of the app that the server accepts.
  final int minimum;
}
```

Add its `info` to the `IssueCatalog` of the client, as `notesIssues` does in [Setup](#setup). The typed call gives it as
`CreateNoteOtherIssue`, and `messageOf` matches its kind there.

### With no generated classes

`problem.issues` has the same kinds with no generator. A `switch` on a kind is not exhaustive, so it needs a last case:

<!-- sample: ../samples/lib/clients/notes_client.dart#kinds -->
```dart
/// Gives the text for the issues of a [problem] with no generated class. A switch on a kind needs a last case.
List<String> textsOf(ProblemResponse problem) => [
  for (final issue in problem.issues)
    switch (issue.kind) {
      TextTaken(:final text) => 'You already have the note "$text".',
      NotebookFull(:final limit) => 'The notebook is full. Its limit is $limit notes.',
      UnknownIssue(:final code) => 'The server refused the note ($code).',
      _ => 'The note is not correct.',
    },
];
```

### If you get an `UnknownIssue`

The client gives an `UnknownIssue`, with the code and the params, if it cannot make the kind:

| Cause | Do |
|---|---|
| No endpoint declares the kind | Add it to the `issues` of the endpoint, or to the catalog with `withDomain` |
| The kind has a hand-written `info` with no `fromParams` | Use `@IssueCode`, or write the `fromParams`. The builder also writes no class for such a kind |
| The params do not agree with the fields of the kind | The server and the client have different versions of the contracts package. Compare them |
| The server is newer than the client | Nothing. Show the text of the last case |

### Test the messages

Play the server with `CadenceAnswer.problem`, which writes the same body as the server:

<!-- sample: ../samples/test/clients_dart_client_test.dart#issues -->
```dart
group('the issues of a new note', () {
  late MkWire wire;
  late CadenceClient client;

  setUp(() {
    wire = MkWire();
    client = notesClient(Uri.parse('https://notes.test'), wire);
  });

  test('a taken text shows at its field, and a full notebook shows on the form', () async {
    wire
      ..next(CadenceAnswer.problem(409, [Issue(const TextTaken('Buy milk'), at: IssuePath.body / 'text')]))
      ..next(CadenceAnswer.problem(409, [Issue(const NotebookFull(100))]));
    expect(await saveNote(client, 'Buy milk'), {'/body/text': 'You already have the note "Buy milk".'});
    expect(await saveNote(client, 'Call mum'), {'': 'The notebook is full. Its limit is 100 notes.'});
  });

  test('an issue of an interceptor and the code of a newer server show a text too', () async {
    wire
      ..next(CadenceAnswer.problem(400, [Issue(const AppTooOld(7))]))
      ..next(CadenceAnswer.problem(409, [Issue(UnknownIssue('notes.archived', const {}, status: 409))]));
    expect(await saveNote(client, 'Call mum'), {'': 'Update the app to save notes.'});
    expect(await saveNote(client, 'Call mum'), {'': 'The server refused the note (notes.archived).'});
  });
});
```

## Issues on the client

`problem.issues` has the kinds of the server, with their pointers:

| Helper | Gives |
|---|---|
| `issues.has<TextTaken>()` | Whether a kind is there |
| `issues.firstOf<TextTaken>()` | The first issue of a kind, with its typed fields |
| `issues.byField()` | The issues by pointer, for example `/body/text`, to show at each field |
| `issues.unclaimed(fields)` | The issues of no field, for a banner |
| `issues.within('/body/lines/0')` | The issues at a pointer and under it |

The client checks a form before it sends it with the same contract: `IncomingCreateNote.contract` gives the same issues
at the same pointers as the server.

## Retries and idempotency keys

`ClientRetry.standard()` sends a request again only if the outcome can change and a repeat is safe:

- The outcome can change: an `Err` that is retryable, a `502`, `503` or `504`, a `429` with a short
  `Retry-After`, or a `409` for an idempotency key in progress or a concurrent update.
- A repeat is safe: the method is `GET`, `HEAD`, `OPTIONS`, `PUT`, `DELETE` or `QUERY`, or the request has an
  idempotency key.

For an endpoint with idempotency keys, the client makes a key if you give none, and keeps it for each attempt.
For a write that the user can try again after a failure, keep your own key until the server decides: a success
or a problem. Give it with `call(..., idempotencyKey:)`.

| Option | Default |
|---|---|
| `maxAttempts` | 3 |
| `backoff` | Exponential, from 200 milliseconds to 5 seconds |
| `maxRetryAfter` | 10 seconds. A longer `Retry-After` goes back to the caller |

## Uploads

An endpoint that consumes `multipart/form-data` gets a multipart body when no codec of the client can encode another
media type of its `consumes`. The client makes the parts from the body of `toRequest`:

| Field of the body | Part |
|---|---|
| A `DataFile` with bytes | A file part, with the filename and the declared type of the file |
| A list of `DataFile` | One file part for each file, with the same name |
| A text, a number, a boolean, a timestamp, a decimal or bytes | A text part |
| `null` | No part |
| Another value, for example a map or a list of texts | A field of the part `json`, which `MultipartCodec` reads back |

`MultipartCodec` on the server thus reads the same Data. A file with no filename gets the name of its field.

<!-- sample: ../samples/lib/clients/upload.dart#upload -->
```dart
/// A photo of a note, as the client sends it.
typedef NotePhoto = ({String noteId, List<int> bytes, String filename, String caption});

/// The upload of a photo. The endpoint consumes `multipart/form-data`, so the client sends a multipart body.
final uploadPhoto = Endpoint<NotePhoto>.put(
  '/notes/:noteId/photo',
  name: 'UploadNotePhoto',
  incoming: RequestContract<NotePhoto>(
    name: 'IncomingNotePhoto',
    read: (r) => Fail(Issues.single(const Malformed('client only'))),
    toRequest: (photo) => ClientRequestParts(
      path: {'noteId': photo.noteId},
      body: {
        'photo': DataFile.bytes(photo.bytes, filename: photo.filename, declaredType: 'image/jpeg'),
        'caption': photo.caption,
      },
    ),
    body: .required,
  ),
  authentication: .none,
  consumes: const {'multipart/form-data'},
  responses: const {204: ResponseSpec.empty()},
);

/// Sends the [photo] through the [client]. The file is a file part, and the caption is a text part.
Future<treble.Result<EndpointResponse>> sendPhoto(CadenceClient client, NotePhoto photo) => uploadPhoto(client, photo);
```

## Tests

`mkApp.wire` from the package `cadence_treble_test` sends each request of the client to an `MkApp`, with no
HTTP. The client code runs against the real handlers:

<!-- sample: ../samples/test/clients_dart_client_test.dart#app -->
```dart
group('against the real handlers', () {
  late CadenceClient client;

  setUp(() {
    final app = MkApp<SharedNotesDeps>(
      routes: sharedNotesRoutes,
      deps: (notes: {'nte_1': const Note('Buy milk')}, ids: MkIds(['nte_2'])),
      authenticator: MkAuthenticator.as('usr_ana'),
    );
    client = notesClient(Uri.parse('https://notes.test'), app.wire);
  });

  test('a note loads with its ETag, and a missing note is missing', () async {
    expect(await loadNote(client, 'nte_1'), isA<NoteLoaded>().having((v) => v.note.text, 'text', 'Buy milk'));
    expect(await loadNote(client, 'nte_9'), isA<NoteMissing>());
  });

  test('a taken text comes back as the kind of the server, at its field', () async {
    expect(await submitNote(client, 'Call mum'), isEmpty);
    final fields = await submitNote(client, 'Buy milk');
    expect(fields['/body/text']!.single.kind, isA<TextTaken>().having((k) => k.text, 'text', 'Buy milk'));
  });
});
```

treble's `MkWire` plays the server. `CadenceAnswer.of` encodes a body with the real contract, and
`CadenceAnswer.problem` makes the problem body of the server from issue kinds. Both write the JSON as the server does,
so a timestamp, bytes and a decimal become text:

<!-- sample: ../samples/test/clients_dart_client_test.dart#wire -->
```dart
group('with answers of MkWire', () {
  late MkWire wire;
  late CadenceClient client;

  setUp(() {
    wire = MkWire();
    client = notesClient(Uri.parse('https://notes.test'), wire);
  });

  test('a 500 shows the request id for support', () async {
    wire.next(CadenceAnswer.problem(500, [Issue(const Unexpected('the database failed'))], requestId: 'req_42'));
    expect(await loadNote(client, 'nte_1'), isA<NoteFailed>().having((v) => v.reference, 'reference', 'req_42'));
  });

  test('the body of an answer is encoded with the real contract', () async {
    wire.next(CadenceAnswer.of(200, Note.contract, const Note('Buy milk'), headers: {'etag': '"1"'}));
    expect(await loadNote(client, 'nte_1'), isA<NoteLoaded>().having((v) => v.etag, 'etag', '"1"'));
  });
});
```

## Limits

- There is no `expectHandlesEveryStatus` and no `MkAnswer.timeout()` yet.
- `ResponseMeta` has no typed `RateLimit` headers. Read them from `meta.headers`.
- A multipart body cannot send a `DataFile.stream`. Read the file into bytes first.
- To build a client before the service exists, use [the mock server](../testing/mock-server.md).
