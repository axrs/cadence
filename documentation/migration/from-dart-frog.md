# Moving from dart_frog

Keep the dart_frog project, its file routes and its `dart_frog dev`, and move the routes to cadence one file at a
time. Each moved route gets a contract, the problems of cadence, `405` with `Allow`, and the tests of cadence. This
page describes cadence 0.1, a pre-release.

## When to use it

| You have | Do |
|---|---|
| A dart_frog project that you want to keep | Move each route file to `cadenceFrog` (mode A). This page |
| A dart_frog project that you want to leave | Give each request to cadence with `cadenceApp` (mode B), then move to [shelf](../runtimes/shelf.md) |
| A new service | `cadence create --runtime dart_frog`. See [running on dart_frog](../runtimes/dart-frog.md) |

## Before

A route file reads its dependencies from the context, checks the method, and makes each error itself:

<!-- sample: ../samples/lib/migration/dart_frog_before.dart#middleware -->
```dart
/// `routes/_middleware.dart`: gives the store to each request.
Handler beforeMiddleware(Handler handler) =>
    handler.use(provider<NoteStore>((context) => NoteStore({'nte_1': const Note('Buy milk')})));
```

<!-- sample: ../samples/lib/migration/dart_frog_before.dart#route -->
```dart
/// `routes/notes/[noteId].dart`: reads the note, and writes its JSON. The file checks the method and makes each
/// error itself.
Future<Response> beforeNote(RequestContext context, String noteId) async {
  if (context.request.method != .get) {
    return Response(statusCode: 405);
  }
  final note = context.read<NoteStore>().notes[noteId];
  if (note == null) {
    return Response.json(statusCode: 404, body: {'error': 'not found'});
  }
  return Response.json(body: {'text': note.text});
}
```

## Steps

1. Add `cadence`, `cadence_contract` and `cadence_dart_frog` to the `pubspec.yaml` of the project.
2. For each route, write the endpoint, its contracts and its handler. The handler gets its stores from the
   dependencies of the app, not from the context. See [the architecture](../concepts/architecture.md).
3. Build the app in `App.build`, with the stores in the root `R`. A service that a dart_frog provider gave before
   goes in the root.
4. In `routes/_middleware.dart`, give the app to each request.
5. Change each route file to `cadenceFrog`.
6. Optional: add a catch-all for the paths that have no file, for example `/openapi.json`.

Move one file at a time. A file that is not moved yet keeps its own code, and both kinds of files run in the same
server.

## After

The middleware builds the app one time:

<!-- sample: ../samples/lib/migration/dart_frog_after.dart#middleware -->
```dart
/// `routes/_middleware.dart`: builds the cadence app one time, and gives it to each request. If the app does not
/// build, each request gets `503`.
Handler afterMiddleware(Handler handler) =>
    handler.use(cadenceProvider(() => buildNotesApp((notes: NoteStore({'nte_1': const Note('Buy milk')})))));
```

A route file gives each method to its cadence routes. The keys of `routes:` are the `HttpMethod` of dart_frog,
and the path parameters come from the file name:

<!-- sample: ../samples/lib/migration/dart_frog_after.dart#route -->
```dart
/// The cadence route of the endpoint `getNote`. The handler is the one of the app.
final noteRoute = Route<String, NotesDeps>.of(getNote, (deps) => GetNoteHandler(deps.notes));

/// `routes/notes/[noteId].dart`: dart_frog finds the file, and cadence serves the method. The contract reads the
/// id, the engine gives `405` with `Allow` for other methods, and each error is a problem.
Future<Response> afterNote(RequestContext context, String noteId) => cadenceFrog(
  context,
  routes: {
    .get: [noteRoute],
  },
  pathParameters: {'noteId': noteId},
);
```

The catch-all gives each other request to the app. This is mode B:

<!-- sample: ../samples/lib/migration/dart_frog_after.dart#catch-all -->
```dart
/// `routes/[...path].dart`: gives each other request to the app. Use it to move the routes one at a time. You can
/// also use it to give each request to cadence (mode B). dart_frog gives the path as the second argument. The app reads
/// the path from the request.
Future<Response> afterOther(RequestContext context, String _) => cadenceApp(context);
```

## What changes

| Before | After |
|---|---|
| The file checks the method, and gives `405` with no `Allow` | The engine gives `405` with `Allow` |
| Each error has its own shape, for example `{"error": "not found"}` | Each error is a problem: `application/problem+json`, with the code of each issue |
| `context.read<NoteStore>()` in each file | The handler gets its stores from `D`, which the unit of work makes for each request |
| The middleware makes the dependencies for each request | The app builds one time. If it does not build, each request gets `503`, and the issues go to the standard error |
| The tests call `onRequest` with a fake context | The tests send requests to `MkApp`. See [testing](../testing/README.md) |

Both `cadence` and `dart_frog` have a `RequestContext` and an `HttpMethod`. In a file that imports both, hide one
of them, for example `import 'package:cadence/cadence.dart' hide RequestContext, HttpMethod;`.

## Jobs and a graceful stop

`cadenceProvider` builds the app at the first request. To build it before the server opens, and to run the job
workers and the outbox relay in the process, use a `CadenceHost` in `lib/host.dart`, `host.provider` in the
middleware, and `host.run` in `main.dart`. See [running on dart_frog](../runtimes/dart-frog.md#setup).

## Tests

The sample test serves the code before and after with the `serve` of dart_frog. The success is the same, and the
errors become problems:

```dart
expect((await send('GET', '/notes/nte_9')).$3, {'error': 'not found'});      // before
expect((status, type), (404, 'application/problem+json'));                     // after
```

The full test is `documentation/samples/test/migration_dart_frog_test.dart`.

## Limits

- The response of a moved route changes: its errors are problems. Tell the clients before you move a route, or
  keep the old shape in a route that you have not moved.
- dart_frog serves with `shelf_io`. It adds `X-Powered-By`, and writes the values of a repeated header on one line.

