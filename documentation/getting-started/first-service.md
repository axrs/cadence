# The first service

Make a service with `cadence create`, serve it on your computer, send it requests, and read the trace of a request
in the explorer.

Before you start, [install cadence](installation.md). The page uses the folder `~/cadence` for the checkout of
cadence.

## Make the service

```sh
cadence create my_notes --cadence-path ~/cadence
```

The command writes a project to the folder `my_notes`, then runs `dart pub get` and `dart format`. It ends with
the next steps:

<!-- output: cadence create -->
```text
The service my_notes is ready. Next:
  cd my_notes/my_notes_service
  cadence check
  dart test
  cadence dev
```

`--cadence-path` makes the project use the packages of your checkout. The paths of your machine go in
`pubspec_overrides.yaml`, which git ignores. The CI workflow of the project checks out cadence next to the project
and writes its own paths, and the `README.md` of the project tells a colleague how to do the same. When the packages
are on pub.dev, leave the option out.

The project has two packages: `my_notes_contracts`, with the public contracts, and `my_notes_service`, with the
handlers and the app. [The project layout](project-layout.md) describes each file.

## Check it

```sh
cd my_notes/my_notes_service
cadence check
dart test
```

`cadence check` builds the app and gives every startup issue at once, then compares the contracts with their
snapshots. `dart test` runs the tests of the service. Both pass on the first run.

## Serve it

```sh
cadence dev
```

The command serves the app on port 8080, with the notes of the dev root. It lists the routes, then:

<!-- output: cadence dev -->
```text
Listening on http://localhost:8080
Explorer: http://localhost:8080/_my_notes
```

Before these lines, the command writes two notes that are correct for a dev server:

- A warning that `SecurityPolicy.relaxed()` is on. `cadence dev` uses it to show the details of each problem. The
  server of `bin/server.dart` uses the strict policy.
- `cadence.yaml has no auth.dev, so each caller is anonymous`. The service has no route that needs a caller. When you
  add one, see [authentication](../guides/authentication.md).

Set the environment variable `PORT` to use another port. Press Ctrl+C to stop the server.

## Send a request

In a second terminal:

```sh
curl -i http://localhost:8080/notes/nte_1
```

The response, with some headers left out:

<!-- response: GET /notes/nte_1 -->
```http
HTTP/1.1 200 OK
content-type: application/json
vary: Accept

{"id": "nte_1", "title": "Welcome", "text": "This note comes from devRoot."}
```

The note comes from the dev root in `lib/roots.dart`. It keeps the notes in memory:

<!-- template: my_notes_service/lib/roots.dart -->
```dart
/// Makes the root of `cadence dev` and of `bin/server.dart`: a store in memory with one note, `nte_1`.
MyNotesDeps devRoot() => MyNotesDeps(
  notes: InMemoryNoteStore(const [Note(id: 'nte_1', title: 'Welcome', text: 'This note comes from devRoot.')]),
);
```

The endpoint `GetNote`, in `my_notes_contracts/lib/notes/get_note.dart`, gives the method, the path, the contract
of the request and the responses:

<!-- template: my_notes_contracts/lib/notes/get_note.dart -->
```dart
/// `GET /notes/:noteId`: gets one note.
///
/// The handler gives `404` if there is no note with the id.
const getNote = Endpoint<String>.get(
  '/notes/:noteId',
  name: 'GetNote',
  incoming: incomingGetNote,
  authentication: Authentication.none,
  description: 'Fetch one note.',
  responses: {200: ResponseSpec.of(OutgoingNote.contract)},
  issues: {NotFound.info},
);
```

The handler, in `my_notes_service/lib/notes/get_note_handler.dart`, gets the note from the store. It returns a
`Reply` and does not throw:

<!-- template: my_notes_service/lib/notes/get_note_handler.dart -->
```dart
/// Gives one note.
///
/// If the store fails, the reply has the issues of the store. If there is no note with the id, the reply is `404`.
/// The handler does not throw.
///
/// This handler is a class, to show each part of a handler: the route, the function that gets the dependencies, and
/// `handle`. A short handler with no gates can also be a function with `Route.handle`. See the page Handlers.
final class GetNoteHandler extends ActionHandler<String> {
  /// Makes the handler with the store of the notes.
  GetNoteHandler(this._notes);

  final NoteStore _notes;

  /// The route of `GetNote`.
  static const route = Route<String, MyNotesDeps>.of(getNote, _create);

  static GetNoteHandler _create(MyNotesDeps deps) => GetNoteHandler(deps.notes);

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (await _notes.findById(incoming)) {
    Fail(:final issues) => Reply.reject(issues),
    Pass(value: null) => Reply.fail(NotFound('note', id: incoming)),
    Pass(value: final note?) => Reply.ok(
      OutgoingNote.contract.of(OutgoingNote(id: note.id, title: note.title, text: note.text)),
    ),
  };
}
```

## Get a problem

Ask for a note that does not exist:

```sh
curl -i http://localhost:8080/notes/nte_9
```

<!-- response: GET /notes/nte_9 -->
```http
HTTP/1.1 404 Not Found
content-type: application/problem+json

{
  "type": "about:blank",
  "title": "The resource was not found",
  "status": 404,
  "requestId": "req_6835af5571b8e714b7f21597",
  "issues": [
    {
      "code": "my_notes.not_found",
      "source": "resource",
      "message": "The note does not exist",
      "params": {"resource": "note", "id": "nte_9"}
    }
  ]
}
```

Each failure is a problem document (RFC 9457) with a list of issues. The request id is different for each request.
The codes of the framework start with the namespace of the service, `my_notes`: `cadence create` gives the name
of the project to `serviceNamespace` in `lib/build_my_notes_app.dart`.

Now give an id that is not a note id:

```sh
curl -i http://localhost:8080/notes/x
```

<!-- response: GET /notes/x -->
```http
HTTP/1.1 422 Unprocessable Content
content-type: application/problem+json

{
  "type": "about:blank",
  "title": "The request cannot be processed",
  "status": 422,
  "requestId": "req_010b2e8b1c24f0933c2be422",
  "issues": [
    {
      "code": "my_notes.invalid_format",
      "source": "path",
      "pointer": "/path/noteId",
      "message": "Must be a note id",
      "params": {"format": "pattern", "name": "note id"},
      "received": "x"
    }
  ]
}
```

The contract of the request reads the path with the rule `NoteRules.id`, so the handler never sees the bad id. The
pointer `/path/noteId` tells the client which part of the request is wrong. `received` is the value that
the client sent. A production app also sends it, so wrap a field that holds a secret in `SensitiveField`.

## Read the API

Open `http://localhost:8080/openapi` in a browser. The page shows the OpenAPI document of the service: each
operation, with its parameters, its schemas and its problems. A tool reads the same document at `/openapi.json`. To
serve only the document, give `ui: .none` to `openApiRoutes` in `my_notes_service/lib/build_my_notes_app.dart`. See
[OpenAPI](../clients/openapi.md).

## Read the trace

Open `http://localhost:8080/_my_notes` in a browser. The explorer lists the requests. For a response with a status
of 400 or more, `cadence dev` also writes the link to the trace in the terminal:

```text
GET /notes/nte_9 404: http://localhost:8080/_my_notes/traces/req_6835af5571b8e714b7f21597
```

The trace gives each node of the [request flow](../concepts/request-flow.md) that the request visited, with its
answer. The request for `nte_9` went through the system checks, read the path at `from_content`, and stopped at
`handle` with 404, where the handler replied with `NotFound`. The request for `x` stopped at `from_content` with
422.

## Next

- [Add an endpoint](add-an-endpoint.md): `POST /notes`, from the contract to the test.
- [The project layout](project-layout.md): the files of the project and the dev loop.
- [The tutorial](../tutorial/README.md): build a complete service, one step at a time.
- [Concepts](../concepts/README.md): the ideas behind the code on this page.
