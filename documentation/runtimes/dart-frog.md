# Running on dart_frog

Serve a cadence app from a dart_frog project. dart_frog finds the route files and runs the server; cadence runs
the request flow of each route. This page describes cadence 0.1, a pre-release.

## When to use it

| You want | Use |
|---|---|
| The file routes and the tools of dart_frog, with cadence for each route | Mode A: `cadenceFrog` in each route file |
| One catch-all file, and the routes of cadence | Mode B: `cadenceApp` in `routes/[...path].dart` |
| No dart_frog | [shelf](shelf.md) |
| To move an existing dart_frog project | [Moving from dart_frog](../migration/from-dart-frog.md) |

The two modes can be mixed: a file route for some paths, and a catch-all for the rest.

## Setup

`cadence create <name> --runtime dart_frog` makes the project. A `CadenceHost` joins the middleware, which gives
the app to each request, and `main.dart`, which builds the app before the server opens:

<!-- sample: ../samples/lib/runtimes/dart_frog.dart#host -->
```dart
/// `lib/host.dart`: the app of the service on dart_frog. Give `jobs: true` when the app has jobs.
final notesHost = CadenceHost<NotesDeps, NotesDeps>(
  () => buildNotesApp((notes: NoteStore({'nte_1': const Note('Buy milk')}))),
);

/// `routes/_middleware.dart`: gives the app to each request.
Handler hostMiddleware(Handler handler) => handler.use(notesHost.provider);

/// `main.dart`: builds the app before the server opens, and stops the workers on `SIGTERM`.
Future<HttpServer> run(Handler handler, InternetAddress ip, int port) => notesHost.run(handler, ip, port);
```

With `jobs: true`, the host runs the job workers in the process. With `relay:`, it runs the outbox relay. On
`SIGTERM`, the server closes, then the open requests, the after-response work and the workers finish in
`shutdownTimeout`, 10 seconds by default. Windows has no `SIGTERM`, so there only Ctrl+C stops the server.

Without a host, `cadenceProvider(build)` in the middleware builds the app at the first request. If the app does
not build, the server does not stop: each request gets `503`, and the issues go to the standard error one time.

## Mode A: file routes

dart_frog finds the file and gives the path parameters. `cadenceFrog` serves the request with an app that has only
the routes of the file, so the engine gives `405` with `Allow` for another method:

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

- The keys of `routes:` are the `HttpMethod` of dart_frog.
- Each method takes a list of routes, so the engine can choose by version, for example
  `HttpMethod.get: [GetNoteHandler.route, GetNoteV2Handler.route]`.
- A route that the app does not have gives `500`, and the issues go to the standard error one time.
- For path versioning, add a file for each version, for example `routes/v2/notes/[noteId].dart`, or use mode B.

## Mode B: a catch-all

The catch-all gives each request to the app. The app matches the path, so the routes are the routes of cadence:

<!-- sample: ../samples/lib/migration/dart_frog_after.dart#catch-all -->
```dart
/// `routes/[...path].dart`: gives each other request to the app. Use it to move the routes one at a time. You can
/// also use it to give each request to cadence (mode B). dart_frog gives the path as the second argument. The app reads
/// the path from the request.
Future<Response> afterOther(RequestContext context, String _) => cadenceApp(context);
```

Use it for the routes of cadence that have no file, for example the OpenAPI document and the admin routes.

## Names

Both `cadence` and `dart_frog` have a `RequestContext` and an `HttpMethod`. In a file that imports both, hide one
of them: `import 'package:cadence/cadence.dart' hide RequestContext, HttpMethod;`. A handler gets the
`RequestContext` of cadence.

## Tests

The sample test starts the host with `run`, as `main.dart` does, and serves each mode:

```dart
route = (context) => afterNote(context, context.request.uri.pathSegments.last);   // mode A
expect((await send('DELETE', '/notes/nte_1')).$1, 405);

route = (context) => afterOther(context, context.request.uri.path);              // mode B
expect((await send('GET', '/nothing')).$1, 404);
```

The full test is `documentation/samples/test/runtimes_dart_frog_test.dart`. For the handlers, use `MkApp`: it needs
no server. The tests of `cadence_dart_frog` run the conformance suite on dart_frog. `cadence dev`
serves the app on shelf, with the trace explorer.

## Limits

dart_frog serves with `shelf_io`, not with the server of `cadence_shelf`. The conformance suite allows three
differences:

- dart_frog adds `X-Powered-By`. Give `poweredByHeader: null` to `serve` to remove it.
- `shelf_io` writes the values of a repeated header on one line, except `Set-Cookie`.
- A response with no body keeps the content type `text/plain; charset=utf-8`.

`CadenceHost.run` serves with the `serve` function of dart_frog, and applies the time limits of a connection
([timeouts](../guides/security.md#timeouts)):

- The `write` time of the app: the server closes the connection of a client that does not read the response.
- The idle time of a kept-alive connection: `timeouts: ServerTimeouts(idle: ...)` of `run`, 60 seconds by default.

`CadenceHost.serve` does the same without `start`. If you call the `serve` function of dart_frog yourself, the
server does not use the `write` time, and its idle time is the 120 seconds of `dart:io`. The `request` and
`bodyIdle` times always apply, because the engine reads the body. The `write` time does not limit the last bytes of
a response, because `shelf_io` writes the end of the response.

The plugins of the `dart_frog` command are not part of cadence.

## Performance

See [the benchmark of the local servers](benchmark.md): the servers with one process are close.

