# cadence

The core of cadence: the decision engine, the routes, the handlers, the codecs, the units of work, the effects and
the jobs. A request follows the HTTP decision diagram, and the same app runs on each runtime. This package is part
of cadence 0.1, a pre-release.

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

The package is not on pub.dev yet. Until it is, use a path dependency to a checkout of the cadence repository
(see [Installation](../../documentation/getting-started/installation.md)):

```yaml
dependencies:
  cadence:
    path: ../cadence/packages/cadence
  cadence_contract:
    path: ../cadence/packages/cadence_contract
```

An app also needs an adapter, for example `cadence_shelf`, to serve the app. When the packages are on pub.dev, use
`dart pub add cadence cadence_contract cadence_shelf`.

## Example

Build an app from its routes. `App.build` does no I/O:

<!-- sample: ../../documentation/samples/lib/concepts/architecture.dart#build -->
```dart
/// Builds the app from the [root]. `App.build` does no I/O. If a check fails, the `Fail` lists each issue.
Checked<App<NotesDeps, NotesDeps>> buildNotesApp(NotesDeps root) => App.build<NotesDeps, NotesDeps>(
  routes: [Route.of(getNote, (deps) => GetNoteHandler(deps.notes))],
  root: root,
  work: const UnitOfWork.none(reason: 'the notes are in memory'),
);
```

Call the app with no server. Each adapter makes a `RawRequest` in the same way:

<!-- sample: ../../documentation/samples/lib/concepts/architecture.dart#call -->
```dart
/// Sends `GET /notes/[id]` to the [app], with no server. Each adapter makes a `RawRequest` in the same way.
Future<RawResponse> getNoteOf(App<NotesDeps, NotesDeps> app, String id) => app.call(
  RawRequest(
    method: HttpMethod.get,
    uri: Uri.parse('/notes/$id'),
    headers: Headers.of({'accept': 'application/json'}),
    body: RequestBody.empty(),
    meta: const RequestMeta(requestId: 'req_1', source: 'test'),
  ),
);
```

[example/example.dart](example/example.dart) has the full app, and runs with `dart run example/example.dart`.

## Its place in the packages

- It depends on `cadence_contract`, `crypto` (for hashes and signatures) and `timezone` (for the schedules of jobs).
- It does not import `dart:io`, `shelf`, `dart_frog` or an AWS SDK. The adapters connect it to a transport:
  `cadence_shelf`, `cadence_lambda`, `cadence_dart_frog` and `cadence_relic`. `cadence_io` has the parts of a
  server that use `dart:io`.
- The stores of a database are in other packages, for example `cadence_sql` and `cadence_aws`.

`dart run tool/check_imports.dart` checks these rules. See [Packages](../../documentation/reference/packages.md).

## Documentation

- [Architecture](../../documentation/concepts/architecture.md) and [The request flow](../../documentation/concepts/request-flow.md)
- [Handlers](../../documentation/concepts/handlers.md) and [Units of work](../../documentation/concepts/units-of-work.md)
- [The guides](../../documentation/guides/README.md)
- [The decision nodes](../../documentation/reference/nodes.md) and [The policies, headers and metrics](../../documentation/reference/policies-headers-metrics.md)
