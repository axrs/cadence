# Moving from shelf

Keep the shelf server, and move its routes to cadence one path at a time. When each route is moved, change the
server to `serveShelf`. This page describes cadence 0.1, a pre-release.

## When to use it

| You have | Do |
|---|---|
| A shelf service that you want to move in steps | Send the moved paths to `toShelf(app)`. This page |
| A shelf website or app that stays, with an API next to it | Put the app in front of the website with a `Cascade`. See [in a shelf app](../runtimes/shelf.md#in-a-shelf-app) |
| A new service | `cadence create`. See [shelf and local servers](../runtimes/shelf.md) |

## Before

A shelf handler matches each path, checks the method, and makes each error itself:

<!-- sample: ../samples/lib/migration/shelf_before.dart#handler -->
```dart
/// The handler of the old service. It matches each path, checks the method, and makes each error itself.
shelf.Handler oldHandler(NoteStore store) => (request) {
  const json = {'content-type': 'application/json'};
  switch (request.url.pathSegments) {
    case ['notes', final noteId]:
      if (request.method != 'GET') return shelf.Response(405);
      final note = store.notes[noteId];
      if (note == null) return shelf.Response.notFound(jsonEncode({'error': 'not found'}), headers: json);
      return shelf.Response.ok(jsonEncode({'text': note.text}), headers: json);
    case ['health']:
      return shelf.Response.ok('ok');
    default:
      return shelf.Response.notFound('not found');
  }
};
```

The service starts with `shelf_io`:

<!-- sample: ../samples/lib/migration/shelf_before.dart#serve -->
```dart
/// Starts the old service with `shelf_io`.
Future<HttpServer> serveOld(NoteStore store, int port) => shelf_io.serve(
  const shelf.Pipeline().addMiddleware(shelf.logRequests()).addHandler(oldHandler(store)),
  'localhost',
  port,
);
```

## Steps

1. Add `cadence`, `cadence_contract` and `cadence_shelf` to the `pubspec.yaml` of the service.
2. For one path, write the endpoint, its contracts and its handler. The handler gets its stores from the
   dependencies of the app. See [the architecture](../concepts/architecture.md).
3. Build the app in `App.build`, with the stores in the root `R`.
4. Send the requests of the moved path to `toShelf(app)`, and each other request to the old handler.
5. Remove the code of the moved path from the old handler. Move the next path.
6. When the old handler has no paths, serve the app with `serveShelf`, and remove the old handler.

## During the move

A small handler chooses by the path:

<!-- sample: ../samples/lib/migration/shelf_after.dart#during -->
```dart
/// The paths that cadence serves now. Add a path when you move its route.
const movedPaths = ['notes/'];

/// Sends each request of a moved path to the cadence app, and each other request to the old handler.
///
/// The app gives each response of a moved path, also a `404` for a note that does not exist.
shelf.Handler duringMove(App<NotesDeps, NotesDeps> app, shelf.Handler old) {
  final cadence = toShelf(app);
  return (request) => movedPaths.any(request.url.path.startsWith) ? cadence(request) : old(request);
}
```

Do not use a `Cascade` with the app first while you move. A `Cascade` gives each `404` and `405` to the next
handler, also the `404` of a note that does not exist. Then the old handler answers for a path that cadence owns.

The shelf middleware of the old service, for example `logRequests`, can stay around the whole handler. Remove a
middleware that does the work of cadence for the moved paths, for example CORS or the format of an error: cadence
does that work itself. See [security defaults, CORS and limits](../guides/security.md).

## After

The app serves each path:

<!-- sample: ../samples/lib/migration/shelf_after.dart#after -->
```dart
/// Serves the service with cadence only, after the move of each route.
///
/// `serveShelf` builds the app, stops on `SIGINT` or `SIGTERM`, and waits for the work after each response.
Future<void> serveAfter(NoteStore store, int port) => serveShelf<NotesDeps, NotesDeps>(
  () async => buildNotesApp((notes: store)),
  port: port,
);
```

`serveShelf` adds what `shelf_io.serve` does not have: a stop on `SIGINT` and `SIGTERM` that waits for the open
requests, the work after each response, and an optional admin port. See [shelf and local servers](../runtimes/shelf.md).

## What changes

| In shelf | In cadence |
|---|---|
| A `switch` on `request.url.pathSegments`, or a router | An `Endpoint` with a path template, for example `/notes/:noteId` |
| `if (request.method != 'GET') return Response(405)` | The engine gives `405` with `Allow` |
| `jsonEncode({'error': …})` with a status | A `Reject` with issues. The client gets a problem document |
| Values that a middleware puts in `request.context` | The dependencies `R` and `D` of the app |
| `shelf_io.serve` | `serveShelf`, or `startShelf` in a test |
| A test that calls the handler with a `Request` | The same test works. The kit of [testing handlers](../testing/handlers.md) also tests a handler with no HTTP |

## Tests

The tests of the old service still work, because the result is a shelf `Handler`. A test calls it with a shelf
`Request`:

<!-- sample: ../samples/test/migration_shelf_test.dart#test -->
```dart
test('during the move, cadence serves the moved paths and the old handler serves the other paths', () async {
  final note = await send('GET', '/notes/nte_1');
  expect(note.statusCode, 200);
  expect(jsonDecode(await note.readAsString()), {'text': 'Buy milk'});

  final missing = await send('GET', '/notes/nte_9');
  expect(missing.statusCode, 404);
  expect(missing.headers['content-type'], startsWith('application/problem+json'));

  final health = await send('GET', '/health');
  expect(await health.readAsString(), 'ok');
});
```

## Limits

- A client sees a different error body for a moved path: a problem document, not the old JSON. If a client reads
  the old body, tell it before you move the path.
- `movedPaths` compares the start of each path. Give a start that only the moved routes have, for example `notes/`
  and not `note`.

