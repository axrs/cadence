# Running on relic

Serve a cadence app with [relic](https://pub.dev/packages/relic), a web server shaped like shelf, with typed
headers and a trie router. Serve the app alone with `serveRelic`, or put it inside a `RelicApp` beside other
routes. This page describes cadence 0.1, a pre-release.

## When to use it

| You want | Use |
|---|---|
| One cadence app on a port | `serveRelic`, or [`serveShelf`](shelf.md). Both have the same options |
| cadence under one path, and other relic routes beside it | `RelicApp.mountCadence` |
| The files of a front end, in the app | [`StaticFiles`](../guides/static-files.md) with `DirectorySource` |
| A server in a test | `startRelic` |
| A new service that starts on relic | `cadence create <name> --runtime relic` |

## Setup

`serveRelic` builds the app, writes the route listing, serves the app, and stops on `SIGINT` or `SIGTERM`:

<!-- sample: ../samples/lib/runtimes/relic.dart#main -->
```dart
/// Serves the notes with relic, and stops on `SIGINT` or `SIGTERM`. Behind a load balancer, trust one hop.
Future<void> serveNotesOnRelic() => serveRelic(
  () async => buildNotesApp((notes: NoteStore({'nte_1': const Note('Buy milk')}))),
  host: '0.0.0.0',
  port: 8080,
  clientIp: const ClientIp.fromForwarded(trustedHops: 1),
);
```

If the app does not build, the exit code is 78, and each issue goes to the standard error. If the port does not
open, the exit code is 1.

## Options

The three adapters of `dart:io` (`cadence_shelf`, `cadence_relic` and `cadence_server`) export the same names: all
of `cadence_io`, such as `ClientIp`, `ServerTimeouts` and `configOrExit`, and `AfterResponseQueue`, `JobWorkers`,
`RelayOptions` and `RelayWorker` of `cadence`. Thus a `main` imports one adapter only.

`serveRelic` takes the options of `serveShelf`. See [running on shelf](shelf.md#options).

| Option | Default | What it does |
|---|---|---|
| `host`, `port` | `localhost`, 8080 | The address of the server. `localhost` binds `127.0.0.1`, and the `Listening on` line shows the bound address. In a container, use `0.0.0.0` |
| `clientIp` | `ClientIp.socket()` | The address of the client. Behind a proxy, `ClientIp.fromForwarded(trustedHops:)` |
| `jobs` | `false` | Run the job workers in the process |
| `relay` | None | Run the outbox relay in the process |
| `adminPort`, `adminPrefix` | None, `/_admin` | Serve the admin routes on their own port, and not on the main port, also after a path version such as `/v1/_admin` |
| `timeouts` | `ServerTimeouts.standard` | The idle time of a kept-alive connection: 60 seconds. See [timeouts](../guides/security.md#timeouts) |
| `shutdownTimeout` | 10 seconds | The time for the open requests, the after-response work and the workers at the stop |

## In a test

`startRelic` does the same with no signals and no exit. It gives a `Fail` if the app does not build:

<!-- sample: ../samples/lib/runtimes/relic.dart#start -->
```dart
/// Starts the notes with relic on a free port, with no signals and no exit. Use it in tests.
Future<Checked<CadenceRelicServer>> startNotesOnRelic(NoteStore store) =>
    startRelic(() async => buildNotesApp((notes: store)), port: 0);
```

The `CadenceRelicServer` has `url`, `adminUri`, `stop` and `close`. `stop` lets the open work finish, and gives `false` if the
work did not finish in the time.

## Inside a RelicApp

`mountCadence` serves the app for each method and each path under its path. relic serves the other routes:

<!-- sample: ../samples/lib/runtimes/relic.dart#mount -->
```dart
/// A `RelicApp` that serves a home page, and the notes under `/api`.
///
/// cadence matches the paths under `/api` itself, and gives its own `404` and `405` there.
relic.RelicApp websiteWithNotes(SimpleApp<NotesDeps> notes) => relic.RelicApp()
  ..mountCadence('/api', notes)
  ..get('/', (request) => relic.Response.ok(body: relic.Body.fromString('Welcome')));
```

- The routes of the app match the path without the mount: `GET /api/notes/nte_1` gets to `/notes/:noteId`.
- Under the mount, the app gives its own `404` and `405` with `Allow`. relic sends only the requests under the
  mount to the app.
- The logs of the app show the full path.
- A mount of `/` gives each path to the app.

To give the app to a route of your own, use `cadenceHandler(app)`. It changes the relic request into a cadence
request, runs the app, and changes the response back. It does not throw.

## The differences from shelf

| relic | Why it matters |
|---|---|
| Writes the `Content-Type` and the `Content-Length` from the body | A `Content-Type` header of a handler goes to the body of relic, not to the headers |
| Writes the values of a repeated header on one line, except `Set-Cookie` | HTTP makes the two forms equal for a list header, such as `Vary` (RFC 9110) |
| Has `Headers`, `Request`, `Response`, `Body` and `Handler`, as cadence does | Import relic with a prefix: `import 'package:relic/relic.dart' as relic;` |

The conformance suite allows these differences. The response of each node of the decision diagram is the same as
on shelf.

## Tests

`documentation/samples/test/runtimes_relic_test.dart` starts the server with `startRelic`, and serves a `RelicApp`
with the app under `/api` on a free port. For the handlers, use `MkApp`: it needs no server.

## Limits

- `serveRelic` serves in one isolate. It does not use the `noOfIsolates` of relic.

## Performance

See [the benchmark of the local servers](benchmark.md): the servers with one process are close.

