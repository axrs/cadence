# Endpoints, routes and handlers

The three parts of each operation of an API: the endpoint that describes it, the handler that does it, and the
route that connects them.

## The idea

- An **endpoint**, `Endpoint<I>`, is the public description of one operation: its name, its method and path, its
  request contract, its responses and issues, and its rules for authentication, preconditions, idempotency, limits
  and versions. It is `const` and lives in the contracts package, so a client reads the same endpoint.
- A **handler** does the work for one request. It gets the parsed request `I` and a `RequestContext`, and gives a
  `Reply`. It never throws and never sees the HTTP request.
- A **route**, `Route.of(endpoint, factory)`, connects an endpoint to a handler. The factory gets the dependencies
  `D` of the request and makes the handler.

## Endpoints

<!-- sample: lib/concepts/handlers.dart#endpoint -->
```dart
/// `PUT /notes/:noteId`: replaces the text and the tags of a note.
///
/// A `PUT` needs `If-Match` by default, so two clients cannot overwrite the change of the other client.
const putNote = Endpoint<IncomingPutNote>.put(
  '/notes/:noteId',
  name: 'PutNote',
  incoming: IncomingPutNote.contract,
  responses: {200: ResponseSpec.of(OutgoingNote.contract)},
  issues: {NotFound.info, NoteLocked.info},
  authentication: .none,
  description: 'Replaces the text and the tags of a note.',
);
```

There is a constructor for each method: `Endpoint.get`, `.head`, `.query`, `.post`, `.put`, `.patch` and
`.delete`. Each one has the defaults of its method. For example, `Endpoint.get` has no body, and `Endpoint.put`
and `Endpoint.patch` need `If-Match`.

| Field | What it says |
|---|---|
| `name`, `path` | The name in logs, metrics and the OpenAPI document; the path template, with `:name` parameters |
| `incoming` | The request contract |
| `responses`, `issues` | The contract of each status; the issue kinds that a client can get |
| `authentication`, `access` | `none`, `optional` or `required`; the scopes or permissions |
| `preconditions` | `none`, `ifMatchRequired` or `ifMatchOrUnmodifiedSinceRequired` |
| `idempotency` | Whether the request takes an `Idempotency-Key` |
| `maxBodyBytes`, `consumes`, `timeouts` | The limits of the request and its media types |
| `versions`, `cache`, `rateLimits` | The API versions, the cache policy and the rate limits |
| `description`, `tags` | Text for the OpenAPI document |

`App.build` checks the endpoints against the app. For example, it refuses an endpoint that needs authentication
when the app has no authenticator, and two routes with the same method and path.

## Handlers

An `ActionHandler<I>` has one method, `handle(incoming, ctx)`. Use it for an operation that is not about one
resource, such as a search or a create. The `GetNoteHandler` of [the architecture page](architecture.md) is an
action handler.

A `ResourceHandler<I, R>` is for an operation on one resource. The engine then does the work that each such
operation repeats:

<!-- sample: lib/concepts/handlers.dart#handler -->
```dart
/// Replaces a note. The engine calls the methods in this sequence:
///
/// 1. [load] finds the note. A missing note gives `404`, and the other methods do not run.
/// 2. [ensureAuthorizedFor] refuses a locked note with `409`.
/// 3. The engine compares `If-Match` with [etag]. A different value gives `412`.
/// 4. [handleFound] writes the change.
final class PutNoteHandler extends ResourceHandler<IncomingPutNote, StoredNote> {
  /// Makes the handler with the [notes].
  PutNoteHandler(this.notes);

  /// The notes.
  final NoteRows notes;

  @override
  Future<Lookup<StoredNote>> load(IncomingPutNote incoming, RequestContext ctx) async =>
      switch (notes[incoming.noteId]) {
        final note? => Lookup.found(note),
        null => Lookup.missing(kind: NotFound('note', id: incoming.noteId)),
      };

  @override
  Checked<void> ensureAuthorizedFor(IncomingPutNote incoming, StoredNote resource, RequestContext ctx) =>
      resource.locked ? Fail(Issues.single(NoteLocked(resource.id))) : .ok;

  @override
  String etag(StoredNote resource) => '"${resource.id}.${resource.version}"';

  @override
  Future<Reply> handleFound(IncomingPutNote incoming, StoredNote note, RequestContext ctx) async {
    final changed = StoredNote(
      id: note.id,
      text: incoming.body.text,
      tags: incoming.body.tags,
      version: note.version + 1,
    );
    notes[note.id] = changed;
    ctx.note('note.version', changed.version);
    return Reply.ok(
      OutgoingNote.contract.of(OutgoingNote(id: changed.id, text: changed.text, tags: changed.tags)),
      headers: Headers.of({'etag': etag(changed)}),
    );
  }
}
```

The methods of a `ResourceHandler`, in the order of the engine:

| Method | Default | What the engine does with it |
|---|---|---|
| `load` | (required) | `Lookup.found`, `.missing`, `.moved` (a redirect), `.gone` (410) or `.failed` |
| `ensureAuthorizedFor` | pass | A `Fail` gives 403, 404 or the status of its issue |
| `etag`, `lastModified` | `null` | Compares `If-Match`, `If-None-Match`, `If-Modified-Since` and `If-Unmodified-Since`; gives 412 or 304 |
| `handleFound` | (required) | The change, when the resource exists |
| `handleMissing` | 404 | The change when the resource does not exist, for example a `PUT` that makes it |

Both kinds of handler also have `ensureAuthorized` and `ensurePaid`, which run before `load` with the request
only. They give 403 or 404, and 402.

With the sample, each case stops at its own node:

| Request | Status | Terminal node |
|---|---|---|
| No `If-Match` | 428 | `is_precondition_required` |
| `If-Match: "nte_1.2"`, an old version | 412 | `has_if_match` |
| A note that does not exist | 404 | `missing` |
| A locked note | 409 | `is_forbidden` |
| `If-Match: "nte_1.3"`, the current version | 200, with `ETag: "nte_1.4"` | `to_content` |

The handler has no code for 428, 412 or 404. Its test needs no HTTP server.

## The request context

`RequestContext` gives the handler what it can know about the request, other than the request contract:

| Member | What it is |
|---|---|
| `requestId`, `endpoint`, `version` | The id of the request, its endpoint and its API version |
| `identity`, `userAs<T>()` | The caller; the user of the app as a `T`, or a `Fail` with 401 |
| `deadline` | When the runtime stops the request; give it to the calls to other systems |
| `effects` | Record an effect, such as an event, that the engine delivers after the commit |
| `logger`, `note` | A log record with the fields of the request; a note in the trace |
| `headers` | The headers. Read a header in the request contract when you can |

## Replies

A handler gives a `Reply`:

| Reply | Status |
|---|---|
| `Reply.ok(payload, headers:)` | 200 |
| `Reply.created(payload, location:)` | 201 with `Location` |
| `Reply.accepted(payload:, monitor:)` | 202 |
| `Reply.noContent()` | 204 |
| `Reply.seeOther(location)`, `Reply.moved(location)` | 303; 301, 302, 307 or 308 |
| `Reply.multipleChoices(payload)` | 300 |
| `Reply.page(contract, page)` | 200 with a page of a list |
| `Reply.fail(kind, at:)`, `Reply.reject(issues, status:)` | A problem, with the status of the issues |
| `Reply.from(checked, onPass)` | `onPass` for a `Pass`, the problem for a `Fail` |

A payload is `Contract.of(value)`: the value and its contract. The engine checks it against the contract, then
encodes it with the codec that the client accepts.

A header name must be a token, and a header value must have only visible ASCII, spaces and tabs. A reply with
another header gives a `500`, because a server cannot send it. For a file name that is not ASCII, use `filename*`
of RFC 8187: `attachment; filename*=UTF-8''r%C3%A9sum%C3%A9.pdf`.

`Reply` has no type argument, but `Endpoint<I>` and `ActionHandler<I>` do. The type argument `I` is the one
incoming value of a request. An endpoint has many responses: each status can have its own contract (200 with a
note, 202 with an operation), and any reply can be a problem. One type argument on `Reply` cannot say "one of
these". So each payload carries its own contract, and the engine checks the value against it when it encodes the
response. The responses of the endpoint go to the OpenAPI document and to `cadence check`. In a test,
`hasContract(OutgoingNote.contract)` checks that a response has the contract that the endpoint declares.

## Routes

<!-- sample: lib/concepts/handlers.dart#route -->
```dart
/// Builds the app with the routes of [putNote] and [deleteNote]. The route factory gets the dependencies, and gives
/// the handler.
Checked<SimpleApp<NoteRows>> buildPutNoteApp(NoteRows notes) => App.build(
  routes: const [Route.of(putNote, PutNoteHandler.new), deleteNoteRoute],
  root: notes,
  work: const UnitOfWork.none(reason: 'the notes are in memory'),
);
```

The factory runs for each request, after the unit of work begins. So a handler gets stores that use the
transaction of its request, and a unit test makes the handler with fakes. Here the dependencies are the map of
the notes, so the factory is the constructor. In a larger app, the factory takes what the handler needs from `D`:
`(deps) => GetNoteHandler(deps.notes)`.

A route can also give its own authenticator, its own `commitWhen`, its own unit of work options, and `hidden` or
`devOnly`.

### A handler as a function

A short handler needs no class. `Route.handle` takes the endpoint and a function. The function gets the incoming
value first, the context second, and the dependencies of the request third:

<!-- sample: lib/concepts/handlers.dart#function -->
```dart
Checked<String> _readNoteId(RequestReader r) {
  final noteId = r.path('noteId', const TextRule(minLength: 1));
  return r.build(() => noteId.value);
}

/// `DELETE /notes/:noteId`: deletes a note.
const deleteNote = Endpoint<String>.delete(
  '/notes/:noteId',
  name: 'DeleteNote',
  incoming: RequestContract(name: 'IncomingDeleteNote', read: _readNoteId),
  responses: {204: ResponseSpec.empty()},
  issues: {NotFound.info},
  authentication: .none,
  description: 'Deletes a note.',
);

/// Deletes the note [noteId] from the [notes]. The incoming value comes first, the context second and the
/// dependencies third.
Future<Reply> removeNote(String noteId, RequestContext ctx, NoteRows notes) async {
  if (notes.remove(noteId) == null) return Reply.fail(NotFound('note', id: noteId));
  return const Reply.noContent();
}

/// The route of [deleteNote]: a function, with no handler class.
const deleteNoteRoute = Route<String, NoteRows>.handle(deleteNote, removeNote);
```

A route with a top-level or a static function is `const`, so it can go in a `const` list of routes. The no-throw
rules of `cadence_lints` examine the function as they examine a handler class.

Use a handler class when the handler has gates (`ensureAuthorized`, `ensurePaid`), when it is a `ResourceHandler`
with `load`, or when it has several helpers. A unit test of a function calls it with a fake context and fake
dependencies, as for the `handle` method of a class.

## How it fits

- [The request flow](request-flow.md): the node of each method of a handler.
- [Contracts, rules and schemas](contracts.md): the request contract of the endpoint.
- [Checked, issues and problems](checked-and-issues.md): the issues of `Reply.fail` and their status.

## Where to use it

- The [tutorial](../tutorial/README.md) builds a service from these parts, one endpoint at a time.
- The [guides](../guides/README.md) set up authentication, preconditions and idempotency on an endpoint.
- The [testing](../testing/README.md) section tests a handler with `MkApp`.
- The guide to [dependencies](../guides/dependencies.md) gives a handler its stores, its clients and its configuration.
