# cadence_relic

The relic adapter for cadence. It serves a cadence app with the [relic](https://pub.dev/packages/relic) web server,
alone or inside a `RelicApp` that you have. This package is part of cadence 0.1, a pre-release.

## What it does

- **`serveRelic`.** Builds the app, writes its routes, and serves it. On `SIGINT` or `SIGTERM`, it finishes the
  open requests, then stops. `startRelic` does the same with no signals, for tests.
- **`cadenceHandler`.** The app as a relic `Handler`.
- **`mountCadence`.** Adds the app under a path of a `RelicApp`, beside other relic routes.
- **Jobs and the outbox.** With `jobs: true` and `relay:`, the same process runs the job workers, the scheduler and
  the outbox relay.

## Install

The package is not on pub.dev yet. Until it is, use a path dependency to a checkout of the cadence repository
(see [Installation](../../documentation/getting-started/installation.md)):

```yaml
dependencies:
  cadence_relic:
    path: ../cadence/packages/cadence_relic
```

When the package is on pub.dev, use `dart pub add cadence_relic`.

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

To use your own `RelicApp`, give the app to `cadenceHandler`:

<!-- sample: ../../documentation/samples/lib/packages/cadence_relic.dart#fallback -->
```dart
await (relic.RelicApp()..fallback = cadenceHandler(app)).serve(port: 8080);
```

`cadenceHandler` changes each relic request with `fromRelic`, runs it on the app, and changes the response with
`toRelicResponse`. It does not throw. The after-response work of a request, for example its `afterCommit` effects,
starts after the response.

relic writes the `Content-Type` and the `Content-Length` from the body of a response. `toRelicResponse` gives the
content type of the cadence body to the relic body, so a `Content-Type` header of the handler does not go to relic
as a header.

relic writes the values of a repeated response header on one line, separated by commas, except `Set-Cookie`. HTTP
treats the two forms as equal for a list header such as `Vary` (RFC 9110, section 5.3).

`cadence` and `relic` both have `Headers`, `Request`, `Response`, `Body` and `Handler`. Import relic with a prefix:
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

Behind a load balancer, give the strategy for the client address: `serveRelic(build, clientIp:
const ClientIp.fromForwarded(trustedHops: 1))`. The default, `ClientIp.socket()`, trusts no header.

With `jobs: true`, `serveRelic` also runs the job workers and the scheduler. With `relay:`, it runs the outbox
relay. With `adminPort`, the admin routes are served only on a second port.

## Its place in the packages

- It depends on `cadence`, `cadence_contract`, `cadence_io` and `relic`.
- It does not import `shelf` or `dart_frog`.
- It is an adapter: the app does not know about relic, and runs unchanged on shelf, dart_frog and AWS Lambda.

`dart run tool/check_imports.dart` checks the rules of the packages. See
[Packages](../../documentation/reference/packages.md).

## Documentation

- [Running on relic](../../documentation/runtimes/relic.md)
- [The checklist for production](../../documentation/operations/production.md)
