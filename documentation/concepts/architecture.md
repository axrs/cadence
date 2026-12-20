# The architecture

How a cadence service is put together: the packages, the transport-neutral core, the app, and the dependencies
that the app gives to its handlers.

## The idea

A cadence service has three layers:

1. **Contracts.** The requests, the responses and the endpoints of the API. They are in their own package, which
   imports only `cadence_contract`, so a Dart or Flutter client can use the same contracts as the server. The check
   of the imports fails if a `*_contracts` package depends on another cadence package at runtime.
2. **The app.** The routes, the handlers and the settings, built by `App.build`. The app takes a `RawRequest` and
   gives a `RawResponse`. It does not know which server or platform sent the request.
3. **An adapter.** It turns the request of a platform into a `RawRequest`, calls the app, and turns the `RawResponse`
   back. There is an adapter for shelf, AWS Lambda, dart_frog and relic, and `cadence_server` serves an app with no
   web framework.

The handlers do not change from one runtime to another. Only the adapter changes.

## The packages

| Package | What it has | Imports |
|---|---|---|
| `cadence_contract` | `Checked`, issues, data, rules, schemas, contracts and endpoints | No `dart:io`, `dart:html` or `shelf`, so a client can use it |
| `cadence` | The core: `App`, the decision engine, routes, codecs, units of work, effects and jobs | `cadence_contract`; no `dart:io`, `shelf`, `dart_frog` or AWS SDK |
| `cadence_io` | The parts of a server that use `dart:io` and no web framework | `cadence`, `dart:io` |
| `cadence_shelf` | Serve an app on shelf, locally or in a container | `cadence`, `shelf` |
| `cadence_lambda` | The AWS Lambda runtime: the Runtime API client and the invocation loop | `cadence`, `dart:io` |
| `cadence_dart_frog` | Serve an app from a dart_frog project | `cadence_shelf`, `dart_frog` |
| `cadence_relic` | Serve an app with the relic web server | `cadence`, `relic` |
| `cadence_server` | Serve an app with `dart:io` only, in one process for each processor | `cadence_io` |
| `cadence_test` | `Mk*` and `Fake*` test tools, matchers and conformance suites | `cadence`, `cadence_auth`, `cadence_io`, `cadence_uploads`, `cadence_webhooks` |
| `cadence_cli` | The `cadence` command | — |

Optional packages add one feature each, and the core does not depend on them:

| Package | What it has |
|---|---|
| `cadence_cbor`, `cadence_xml` | More codecs |
| `cadence_sql` | One Postgres transaction for each request, keyset pages, SQL stores |
| `cadence_sqlite` | One SQLite transaction for each request, keyset pages, SQLite stores, for one process |
| `cadence_aws` | DynamoDB, S3 and CloudWatch stores, with no AWS SDK |
| `cadence_auth` | JWT, OIDC, API keys and HTTP Basic |
| `cadence_webhooks` | Signed incoming webhooks, provider presets and outgoing webhooks |
| `cadence_uploads` | Upload tickets and upload stores |
| `cadence_otel` | OpenTelemetry export over OTLP/HTTP |
| `cadence_slang` | The messages of the problems from the translation files of Slang |
| `cadence_contract_gen`, `cadence_test_gen` | Code generators for contracts and for test doubles |
| `cadence_lints` | Lint rules, for example code that throws in a handler |
| `cadence_treble` | A bridge to the [treble](https://github.com/axrs/treble) HTTP client |
| `cadence_lambda_test` | Test tools for AWS Lambda: a Runtime API in memory and over HTTP, events and conformance adapters |
| `cadence_treble_test` | Test tools for the bridge: a treble wire over an `MkApp`, and the answers of a server |

`tool/check_imports.dart` checks the rules of the imports column on each change. It also checks that no runtime
package depends on `cadence_test`, except a test package such as `cadence_lambda_test`, and that `cadence_test` does
not depend on `cadence_lambda`. [The packages](../reference/packages.md) lists each package with its dependencies
and the imports that it must not use.

## Contracts

The contracts package of an app holds its contracts and endpoints. This sample is a note, and the endpoint
`GET /notes/:noteId` that gives one:

<!-- sample: lib/concepts/architecture.dart#contracts -->
```dart
/// A note, as clients see it. This code goes in the contracts package, which imports only `cadence_contract`.
final class Note {
  /// Makes a note.
  const Note(this.text);

  /// The text of the note.
  final String text;

  /// The contract of a note.
  static const contract = Contract<Note>(name: 'Note', schema: ObjectRule(_read), toData: _toData);

  static Checked<Note> _read(ObjectReader f) {
    final text = f.required('text', const TextRule());
    return f.build(() => Note(text.value));
  }

  static Object? _toData(Note note) => {'text': note.text};
}

/// Reads the id of the note from the path.
Checked<String> readNoteId(RequestReader r) {
  final id = r.path('noteId', const TextRule());
  return r.build(() => id.value);
}

/// `GET /notes/:noteId`.
const getNote = Endpoint<String>(
  name: 'GetNote',
  method: HttpMethod.get,
  path: '/notes/:noteId',
  incoming: RequestContract<String>(name: 'IncomingGetNote', read: readNoteId),
  authentication: .none,
  responses: {200: ResponseSpec.of(Note.contract)},
  issues: {NotFound.info},
);
```

The endpoint says everything that a client needs: the method, the path, how to read the request, whether the
caller must sign in, the responses and the issues. The server checks each request and each response against it.

## Dependencies: `R` and `D`

cadence has no service locator and no dependency injection container. The app chooses its own types:

- `R`, the **root**: what the process makes one time, such as a database pool, clients and the configuration.
- `D`, the **dependencies of a request**: what a handler can use. With a unit of work, `D` is made for each
  request, and its stores use the transaction of the request.

cadence passes these values along and never looks inside them. Only the route factory reads `D`, and a handler gets
what it needs through its constructor:

<!-- sample: lib/concepts/architecture.dart#dependencies -->
```dart
/// The store of the notes. A real app uses a database.
final class NoteStore {
  /// Makes a store with the [notes], by id.
  NoteStore(this.notes);

  /// The notes, by id.
  final Map<String, Note> notes;
}

/// The dependencies of each request: a record of the app. cadence does not look inside it.
typedef NotesDeps = ({NoteStore notes});

/// Gives the note of the id, or `404`. The handler gets its store through the constructor.
final class GetNoteHandler extends ActionHandler<String> {
  /// Makes the handler.
  const GetNoteHandler(this.notes);

  /// The store of the notes.
  final NoteStore notes;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (notes.notes[incoming]) {
    final note? => Reply.ok(Note.contract.of(note)),
    null => Reply.fail(NotFound('note', id: incoming)),
  };
}
```

Because the handler takes a `NoteStore` and not `D`, a unit test builds it directly. `D` can be a record, a class,
a `get_it` container or a riverpod `ProviderContainer`: cadence does not mind. An app that wants one type uses
`SimpleApp<D>`, the same type as `App<D, D>`, as this sample does.

Interceptors run before the unit of work begins, so they see `R` and not `D`.

## The app

`App.build` takes the routes, the root and the settings, and gives `Checked<App<R, D>>`:

<!-- sample: lib/concepts/architecture.dart#build -->
```dart
/// Builds the app from the [root]. `App.build` does no I/O. If a check fails, the `Fail` lists each issue.
Checked<SimpleApp<NotesDeps>> buildNotesApp(NotesDeps root) => App.build(
  routes: [Route.of(getNote, (deps) => GetNoteHandler(deps.notes))],
  root: root,
  work: const UnitOfWork.none(reason: 'the notes are in memory'),
);
```

`App.build` does no I/O. It checks the declarations: two routes with the same method and path, an endpoint that needs
an authenticator when there is none, a path value that the contract reads and the path template does not have, a store
that a feature needs, and more. If a check fails, the `Fail` lists every issue at once, each with the route or the
setting that it is about. Because it does no I/O, the `cadence` command builds the app from a root of fakes to list
its routes and to write its OpenAPI document.

### The settings of an app

Most settings of `App.build` have a default, so a first app gives only `routes`, `root`, `work` and `namespace`. The
other settings are in groups by task. A setting with more than one part takes one value that holds the parts:

| Task | Settings |
|---|---|
| Each app | `routes`, `root`, `work`, `namespace` |
| Stores and background work | `workDefaults`, `commitWhen`, `unbound`, `idempotency: IdempotencyKeys(store:, policy:)`, `effects: EffectHandling(registry:, outbox:, relay:)`, `jobs: Jobs(registry:, store:)`, `operations` |
| Requests and responses | `authenticator`, `codecs`, `system`, `versions`, `methods`, `paging`, `rateLimits`, `security`, `outgoing`, `languages: Languages(messages:, others:, defaultLanguage:)` |
| Operations and tests | `observability`, `interceptors`, `clock`, `flags` |

A startup issue names the part of a group, for example `/settings/effects.outbox` or `/settings/jobs.store`.

## The transport-neutral core

The app takes a `RawRequest` and gives a `RawResponse`. Nothing else crosses the boundary between the app and the
adapter. A test can call the app directly, with no server:

<!-- sample: lib/concepts/architecture.dart#call -->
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

Each adapter does the same: shelf from a shelf `Request`, Lambda from an API Gateway event, dart_frog from its
`RequestContext`. The `RequestMeta` says where the request came from, and gives its id, its deadline and the address
of the client.

## Where to use it

- The [getting started](../getting-started/README.md) section makes a project with this layout.
- The [runtimes](../runtimes/README.md) section has a page for each adapter.
- The [testing](../testing/README.md) section calls the app as this page does.
