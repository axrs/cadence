# cadence

The core of cadence: the decision engine, the routes, the handlers, the codecs, the units of work, the effects and
the jobs. A request follows the HTTP decision diagram, and the same app runs on each runtime.

## What it does

- **App.build.** Checks the routes, the policies and the stores before the app starts, and does no I/O. If a
  check fails, the `Fail` lists each issue.
- **The decision engine.** Each request goes through the nodes of the HTTP decision diagram: the method, the
  authentication, the limits, the negotiation, the preconditions, the handler and the response.
- **Handlers.** A handler gets the parsed request and the app's own dependencies, and returns a `Reply`. It does
  not throw, and it records its effects.
- **Units of work and effects.** Each request runs in a unit of work. The effects go to an outbox in the same
  transaction, and a relay delivers them after the commit.
- **Conventions.** Idempotency keys, rate limits, paging with signed cursors, versions, CORS, streaming and
  background jobs.
- **Operations.** Logs, metrics, the trace of each request, health checks and an OpenAPI document.

## Install

An app needs `cadence`, `cadence_contract` and an adapter, for example `cadence_shelf`. `cadence create` makes a
project that has them. To add them to a project of your own:

```yaml
dependencies:
  cadence: ^1.0.0
  cadence_contract: ^1.0.0
  cadence_shelf: ^1.0.0
```

The packages are not on pub.dev yet. Until then, `pubspec_overrides.yaml` gives the path of a checkout: see
[Add a package of cadence](../../documentation/getting-started/installation.md#add-a-package-of-cadence). After that,
`dart pub add cadence cadence_contract cadence_shelf` adds them.

## Example

Build an app from its routes. `App.build` does no I/O:

<!-- sample: ../../documentation/samples/lib/concepts/architecture.dart#build -->
```dart
/// Builds the app from the [root]. `App.build` does no I/O. If a check fails, the `Fail` lists each issue.
Checked<SimpleApp<NotesDeps>> buildNotesApp(NotesDeps root) => App.build(
  routes: [Route.of(getNote, (deps) => GetNoteHandler(deps.notes))],
  root: root,
  work: const UnitOfWork.none(reason: 'the notes are in memory'),
);
```

Call the app with no server. Each adapter makes a `RawRequest` in the same way:

<!-- sample: ../../documentation/samples/lib/concepts/architecture.dart#call -->
```dart
/// Sends `GET /notes/[id]` to the [app], with no server. Each adapter makes a `RawRequest` in the same way.
Future<RawResponse> getNoteOf(SimpleApp<NotesDeps> app, String id) => app(
  RawRequest(
    method: HttpMethod.get,
    uri: Uri.parse('/notes/$id'),
    headers: Headers.of({'accept': 'application/json'}),
    body: RequestBody.empty(),
    meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
  ),
);
```

[example/example.dart](example/example.dart) has the full app, and runs with `dart run example/example.dart`.

## Its place in the packages

- It depends on `cadence_contract`, `crypto` (for hashes and signatures) and `timezone` (for the schedules of jobs).
- It does not import `dart:io`, `shelf`, `dart_frog` or an AWS SDK. The adapters connect it to a transport:
  `cadence_shelf`, `cadence_server`, `cadence_lambda`, `cadence_dart_frog` and `cadence_relic`. `cadence_io` has the
  parts of a server that use `dart:io`.
- The stores of a database are in other packages: `cadence_sql`, `cadence_sqlite` and `cadence_aws`.

`dart run tool/check_imports.dart` checks these rules. See [Packages](../../documentation/reference/packages.md).

## Documentation

- [Architecture](../../documentation/concepts/architecture.md) and
  [The request flow](../../documentation/concepts/request-flow.md)
- [Handlers](../../documentation/concepts/handlers.md) and
  [Units of work](../../documentation/concepts/units-of-work.md)
- [The guides](../../documentation/guides/README.md)
- [The decision nodes](../../documentation/reference/nodes.md) and
  [The policies, headers and metrics](../../documentation/reference/policies-headers-metrics.md)
