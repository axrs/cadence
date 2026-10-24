# cadence_dart_frog

The dart_frog adapter for cadence. It serves a cadence app from a dart_frog project: some routes (mode A), or all
routes through one catch-all route (mode B). This package is part of cadence 0.1, a pre-release.

## What it does

- **`CadenceHost`.** Builds the app before the server opens, gives it to each request, runs the jobs and the
  outbox relay, and stops on `SIGTERM`.
- **`cadenceProvider`.** A middleware that builds the app one time and provides it to each request. If the build
  fails, each request gets `503`, and the server does not stop.
- **`cadenceFrog`.** Mode A: a file route sends its requests to some routes of the app.
- **`cadenceApp`.** Mode B: the catch-all route `routes/[...path].dart` sends each request to the app.

## Install

The package is not on pub.dev yet. Until it is, use a path dependency to a checkout of the cadence repository
(see [Installation](../../documentation/getting-started/installation.md)):

```yaml
dependencies:
  cadence_dart_frog:
    path: ../cadence/packages/cadence_dart_frog
```

When the package is on pub.dev, use `dart pub add cadence_dart_frog`.

## Example

Give the app to a dart_frog project in three files:

<!-- sample: ../../documentation/samples/lib/runtimes/dart_frog.dart#host -->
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

[example/README.md](example/README.md) has one more example. `cadence create --runtime dart_frog` makes a project
that uses this package.

## Two `RequestContext` types

`cadence` and `dart_frog` both have a `RequestContext`. In a file that imports both, hide one of them:
`import 'package:cadence/cadence.dart' hide RequestContext;`.

## Its place in the packages

- It depends on `cadence`, `cadence_contract`, `cadence_io`, `cadence_shelf` and `dart_frog`. dart_frog runs on
  shelf, so the adapter uses the shelf parts of `cadence_shelf`.
- It is an adapter: the app does not know about dart_frog, and runs unchanged on shelf, relic and AWS Lambda.

`dart run tool/check_imports.dart` checks the rules of the packages. See
[Packages](../../documentation/reference/packages.md).

## Documentation

- [Running on dart_frog](../../documentation/runtimes/dart-frog.md)
- [Moving from dart_frog](../../documentation/migration/from-dart-frog.md)
