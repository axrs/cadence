# cadence_shelf

The shelf adapter for cadence. Serve a cadence app from a local server or a container, or mount it in a shelf
pipeline that you have. This package is part of cadence 0.1, a pre-release.

## What it does

- **`serveShelf`.** Builds the app, writes its routes, and serves it. On `SIGINT` or `SIGTERM`, it finishes the
  open requests, then stops. If the app does not build, it writes each issue and does not open the port.
- **Jobs and the outbox.** With `jobs: true`, the same process runs the job workers and the scheduler. With
  `relay:`, it also runs the outbox relay.
- **The client address.** `ClientIp` reads the address from the connection, or from the header of a proxy that you
  trust.
- **Admin routes.** With `adminPort`, the admin routes are served only on a second port.
- **Shelf parts.** `toShelf` gives the app as a shelf `Handler`, and `fromShelf` changes a shelf request into a
  `RawRequest`.

## Install

The package is not on pub.dev yet. Until it is, use a path dependency to a checkout of the cadence repository
(see [Installation](../../documentation/getting-started/installation.md)):

```yaml
dependencies:
  cadence_shelf:
    path: ../cadence/packages/cadence_shelf
```

When the package is on pub.dev, use `dart pub add cadence_shelf`.

## Example

Serve an app in a container, behind one proxy:

<!-- sample: ../../documentation/samples/lib/runtimes/shelf.dart#serve -->
```dart
/// Serves the notes until `SIGINT` or `SIGTERM`. The settings come from the environment of the process.
Future<void> serveNotes(NoteStore store, Map<String, String> environment) => serveShelf(
  () => buildNotes(store),
  host: '0.0.0.0',
  port: int.tryParse(environment['PORT'] ?? '') ?? 8080,
  adminPort: int.tryParse(environment['ADMIN_PORT'] ?? ''),
  clientIp: const ClientIp.fromForwarded(trustedHops: 1),
  shutdownTimeout: const Duration(seconds: 25),
);
```

[example/example.dart](example/example.dart) serves a full app on `localhost:8080`, and runs with
`dart run example/example.dart`.

## Its place in the packages

- It depends on `cadence`, `cadence_contract`, `cadence_io` and `shelf`.
- It is an adapter: the app does not know about shelf, and runs unchanged on AWS Lambda, dart_frog and relic.
- `cadence create --runtime shelf` makes a project that uses it.

`dart run tool/check_imports.dart` checks the rules of the packages. See
[Packages](../../documentation/reference/packages.md).

## Documentation

- [Running on shelf](../../documentation/runtimes/shelf.md) and [Containers and Cloud Run](../../documentation/runtimes/containers.md)
- [The checklist for production](../../documentation/operations/production.md)
- [Moving from shelf](../../documentation/migration/from-shelf.md): move an app from shelf to cadence, one route at a time
