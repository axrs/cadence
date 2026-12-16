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
  cadence_treble: ^1.0.0
  treble: ^1.0.0
```

Import treble with a prefix, because treble and cadence have types with the same names, for example `Headers`.

The contracts are the ones of the server. A request contract with a `toRequest` function lets the client make
the request:

<!-- sample: ../samples/lib/clients/notes_contracts.dart#contracts -->
```dart
/// Another note has the same text. Clients get the code `notes.text_taken` with the text.
final class TextTaken extends DomainIssue {
  /// Makes the kind for the [text].
  const TextTaken(this.text);

  /// The public description of this kind. A client reads the kind back with `fromParams`.
  static const info = IssueInfo<TextTaken>('notes.text_taken', status: 409, fromParams: _fromParams);

  /// The text that another note has.
  final String text;

  static Checked<TextTaken> _fromParams(Map<String, Object?> params) => switch (params['text']) {
    final String text => Pass(TextTaken(text)),
    _ => Fail(Issues.single(const Required(), at: IssuePath.root / 'text')),
  };

  @override
  IssueInfo<TextTaken> get descriptor => info;

  @override
  Map<String, Object?> get params => {'text': text};
}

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

/// `POST /notes`: `201` with the note, or `409` if another note has the same text.
const createNote = Endpoint<IncomingCreateNote>.post(
  '/notes',
  name: 'CreateNote',
  incoming: IncomingCreateNote.contract,
  authentication: .required,
  idempotency: Idempotency.required(),
  responses: {
    201: ResponseSpec.of(Note.contract, headers: {'location'}),
  },
  issues: {TextTaken.info},
);
```

Make one client for each API. The `IssueCatalog` reads each issue of a problem back into its kind, so add the
kinds of your domain:

<!-- sample: ../samples/lib/clients/notes_client.dart#client -->
```dart
/// The kinds of the issues that the client reads back: the kinds of cadence and the kinds of the notes.
final notesIssues = IssueCatalog.standard().withDomain([TextTaken.info]);

/// The client of the notes API at [base]. The [wire] sends the requests, for example a wire of treble.
CadenceClient notesClient(Uri base, treble.Wire wire) => CadenceClient(
  api: treble.Api(base: base, wire: wire),
  issues: notesIssues,
);
```

If the API has a namespace (`namespace: notes` in its `cadence.yaml`), its problems have `notes.not_found` in place
of `cadence.not_found`. Give the same namespace to the catalog: `IssueCatalog.standard(namespace: 'notes')`. A
code of the catalog that the server does not send becomes an `UnknownIssue`.

## Options

| `CadenceClient` option | Default | What it does |
|---|---|---|
| `api` | None | The treble `Api`: the base URL, the wire, the headers and the timeouts |
| `codecs` | JSON | The codecs of the bodies. The first one that can encode a media type of the `consumes` of the endpoint encodes the request. If the endpoint has no `consumes`, the first one that can encode does. The `codec` of a call overrides it. A text-only codec, such as `XmlCodec`, gives texts; the client reads its numbers and booleans from the text, as the server does |
| `issues` | `IssueCatalog.standard()` | The kinds of the issues. Add yours with `withDomain` |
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

`Answered` needs a type test, because the generic type cannot know the contract of each status. `typed` gives one
class for each documented status, and a `switch` on it is exhaustive:

<!-- sample: ../samples/lib/clients/notes_client.dart#typed -->
```dart
/// The result of a new note: one class for each documented status, and one for the problems.
sealed class CreateNoteResult {
  /// Makes a result.
  const CreateNoteResult();
}

/// `201`: the server made the note at [location].
final class NoteCreated extends CreateNoteResult {
  /// Makes the result.
  const NoteCreated(this.note, this.location);

  /// The new note.
  final Note note;

  /// The URL of the new note.
  final Uri location;
}

/// A status of 400 or more.
final class CreateNoteProblem extends CreateNoteResult {
  /// Makes the result.
  const CreateNoteProblem(this.problem);

  /// The problem, with its status and its issues.
  final ProblemResponse problem;
}

/// The typed call: the generator writes this for each endpoint, or you write it.
final createNoteTyped = createNote.typed<CreateNoteResult>(
  on: {201: (body, meta) => meta.location == null ? null : NoteCreated(body! as Note, meta.location!)},
  problem: CreateNoteProblem.new,
);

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

With `cadence_contract_gen`, the builder `client_responses` writes these classes for each endpoint. A status that
the server adds then stops each `switch` that does not handle it.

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
            - package:shop_contracts/products/get_product.dart
```

The builder writes `lib/products/get_product.responses.g.dart` in the client, with `GetProductResponse` and the
typed call `getProductTyped`. Thus only the client depends on `cadence_treble`: the contracts package and the server
that shares it depend only on `cadence_contract`. Add `cadence_contract_gen` and `build_runner` to the
`dev_dependencies` of the client, and run `dart run build_runner build`.

## Issues on the client

`problem.issues` has the kinds of the server, with their pointers:

| Helper | Gives |
|---|---|
| `issues.has<TextTaken>()` | Whether a kind is there |
| `issues.firstOf<TextTaken>()` | The first issue of a kind, with its typed fields |
| `issues.byField()` | The issues by pointer, for example `/body/text`, to show at each field |
| `issues.unclaimed(fields)` | The issues of no field, for a banner |
| `issues.within('/body/lines/0')` | The issues at a pointer and under it |

A code that the catalog does not know becomes an `UnknownIssue` with its code and params. The client checks a
form before it sends it with the same contract: `IncomingCreateNote.contract` gives the same issues at the same
pointers as the server.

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
