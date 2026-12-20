# cadence_relic

The relic adapter for cadence. It serves a cadence app with the [relic](https://pub.dev/packages/relic) web server,
alone or inside a `RelicApp` that you have.

## What it does

- **`serveRelic`.** Builds the app, writes its routes, and serves it. On `SIGINT` or `SIGTERM`, it finishes the
  open requests, then stops. `startRelic` does the same with no signals, for tests.
- **`toRelic`.** The app as a relic `Handler`.
- **`mountCadence`.** Adds the app under a path of a `RelicApp`, beside other relic routes.
- **Jobs and the outbox.** With `jobs: true` and `relay:`, the same process runs the job workers, the scheduler and
  the outbox relay.

## Install

Add the package to the dependencies of the service:

```yaml
dependencies:
  cadence_relic: ^1.0.0
```

The package is not on pub.dev yet. Until then, `pubspec_overrides.yaml` gives the path of a checkout: see
[Add a package of cadence](../../documentation/getting-started/installation.md#add-a-package-of-cadence). After that,
`dart pub add cadence_relic` adds it.

## Example

Serve an app with relic, behind one proxy:

<!-- sample: ../../documentation/samples/lib/runtimes/relic.dart#main -->
```dart
/// Serves the notes with relic, and stops on `SIGINT` or `SIGTERM`. Behind a load balancer, trust one hop.
Future<void> serveNotesOnRelic() => serveRelic(
  () async => buildNotesApp((notes: NoteStore({'nte_1': const Note('Buy milk')}))),
  host: '0.0.0.0',
  port: 8080,
  clientIp: const ClientIp.fromForwarded(trustedHops: 1),
);
```

[example/README.md](example/README.md) has one more example. 

## Details

`serveRelic` writes the route listing, serves the app, and stops on `SIGINT` or `SIGTERM`. The stop lets the open
requests and the after-response work finish, for `shutdownTimeout` at most. If the app does not build, the exit code
is `78`; if the port does not open, it is `1`. `startRelic` does the same with no signals and no exit, for tests.

To use your own `RelicApp`, give the app to `toRelic`:

<!-- sample: ../../documentation/samples/lib/packages/cadence_relic.dart#fallback -->
```dart
await (relic.RelicApp()..fallback = toRelic(app)).serve(port: 8080);
```

`toRelic` changes each relic request with `fromRelic`, runs it on the app, and changes the response with
`toRelicResponse`. It does not throw. The after-response work of a request, for example its `afterCommit` effects,
starts after the response.

`cadence` and `relic` have some names in common, for example `Request`. Import relic with a prefix:
`import 'package:relic/relic.dart' as relic;`.

To serve the app beside other relic routes, mount it under a path. The routes of the app match the path
without the mount, and the app gives its own `404` and `405` under it:

<!-- sample: ../../documentation/samples/lib/packages/cadence_relic.dart#mount -->
```dart
final server =
    await (relic.RelicApp()
          ..mountCadence('/api', app)
          ..get('/', serveIndexPage))
        .serve(port: 8080);
```

[Running on relic](../../documentation/runtimes/relic.md) gives the options, and what relic changes in a response.

## Its place in the packages

- It depends on `cadence`, `cadence_contract`, `cadence_io` and `relic`.
- It does not import `shelf` or `dart_frog`.
- It is an adapter: the app does not know about relic, and runs unchanged on shelf, dart_frog and AWS Lambda.

`dart run tool/check_imports.dart` checks the rules of the packages. See
[Packages](../../documentation/reference/packages.md).

## Documentation

- [Running on relic](../../documentation/runtimes/relic.md)
- [The checklist for production](../../documentation/operations/production.md)
