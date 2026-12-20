# cadence_server

The cadence HTTP server. It serves a cadence app straight from `dart:io` `HttpServer`, with no shelf and no web
framework around it.

## What it does

- **`ServerWorker`.** One `dart:io` server that serves an app in the current process, with a queue for the
  after-response work of the requests.
- **The mapping.** `fromHttpRequest` and `writeRawResponse` follow the rules of the shelf adapter: each value of a
  repeated header stays, the body is a stream, the request id is `req_` and 24 hexadecimal digits, the source is
  `server`, and the client IP and HTTPS come from `ClientIp`.
- **A graceful stop.** `ServerWorker.stop` lets the open requests finish and drains the after-response work, in a
  time limit.
- **No default headers.** The server sends no default header of `dart:io`. The `SecurityPolicy` of the app decides
  the security headers.

- **Worker processes.** `serveCadence` runs the app in one process for each processor, under a supervisor that
  starts a worker again when it exits.

- **A stop on a signal.** On `SIGINT` or `SIGTERM`, each worker stops gracefully in a time limit. Windows has no
  `SIGTERM`, so there the supervisor stops each worker at once.

- **One port.** The supervisor listens on the public port, and copies each connection to a worker in turn, with
  the address of the client. Thus `ClientIp` in a worker sees the real client. With `PortMode.perWorker`, the
  worker `n` listens on `port + n` instead, for a load balancer in front.

## Install

Add the package to the dependencies of the service:

```yaml
dependencies:
  cadence_server: ^1.0.0
```

The package is not on pub.dev yet. Until then, `pubspec_overrides.yaml` gives the path of a checkout: see
[Add a package of cadence](../../documentation/getting-started/installation.md#add-a-package-of-cadence). After that,
`dart pub add cadence_server` adds it.

## Example

Start one worker with an app that `App.build` gave:

<!-- sample: ../../documentation/samples/lib/packages/cadence_server.dart#worker -->
```dart
final worker = (await ServerWorker.start(app, port: 8080)).valueOrNull!;
print('Listening on ${worker.uri}');
```

[example/README.md](example/README.md) has one more example.

## Its place in the packages

- It depends on `cadence`, `cadence_contract` and `cadence_io`, and on `dart:io`. It never imports `shelf` or
  `dart_frog`.

`dart run tool/check_imports.dart` checks the rules of the packages. See
[Packages](../../documentation/reference/packages.md).

## Documentation

- [Running on cadence_server](../../documentation/runtimes/server.md)
- [Runtimes](../../documentation/runtimes/README.md)
- [Security defaults, CORS and limits](../../documentation/guides/security.md)
