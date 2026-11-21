# cadence

A framework for HTTP services in Dart. You write a handler one time, and it runs unchanged on a local server
(shelf), on AWS Lambda, on dart_frog and on relic. Each request follows the HTTP decision diagram, so the status of
each response comes from one set of rules, and each request has a trace that tells why.

> **Status: pre-release.** The API can change before 1.0, and the packages are not on pub.dev yet. Until they are,
> [install the command from a checkout](documentation/getting-started/installation.md).

## A service

<!-- sample: documentation/samples/lib/front_page/hello_notes.dart#app -->
```dart
/// `GET /notes/:noteId`: one note, or a problem with `404`.
const getNote = Endpoint<String>.get(
  '/notes/:noteId',
  name: 'GetNote',
  incoming: RequestContract(name: 'IncomingGetNote', read: readNoteId),
  authentication: .none,
  responses: {200: ResponseSpec.of(Note.contract)},
  issues: {NotFound.info},
);

/// Gives the note of the id. The handler returns a reply and does not throw.
final class GetNoteHandler extends ActionHandler<String> {
  /// Makes the handler with the [notes], by id.
  const GetNoteHandler(this.notes);

  /// The notes, by id.
  final Map<String, Note> notes;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (notes[incoming]) {
    final note? => Reply.ok(Note.contract.of(note)),
    null => Reply.fail(NotFound('note', incoming)),
  };
}

/// Builds the app. If a check fails, the `Fail` gives each issue, and nothing starts.
Checked<App<Map<String, Note>, Map<String, Note>>> buildApp(Map<String, Note> notes) => App.build(
  routes: const [Route.of(getNote, GetNoteHandler.new)],
  root: notes,
  work: const UnitOfWork.none(reason: 'the notes are in memory'),
);

/// Serves the app on `localhost:8080`.
Future<void> main() => serveShelf(() async => buildApp({'nte_1': const Note('Buy milk')}));
```

`GET /notes/nte_1` gives `{"text": "Buy milk"}`. `GET /notes/nte_9` gives 404 with a problem document
(RFC 9457), and `GET /notes` gives 404 too, from the router. The handler never sees a request that its contract does
not accept, and it never throws: each failure is a list of issues.

## Features

- **The decision diagram.** Each request goes through the same nodes: authentication, content negotiation,
  conditional requests, the handler and the response. See [the request flow](documentation/concepts/request-flow.md).
- **No throwing.** Public APIs give `Checked` (`Pass` or `Fail`), and a `Fail` lists every issue at once. See
  [Checked, issues and problems](documentation/concepts/checked-and-issues.md).
- **Contracts.** Rules for each field, shared with clients in a package of their own, with JSON Schema, OpenAPI and
  snapshots. See [contracts, rules and schemas](documentation/concepts/contracts.md).
- **Resources.** ETags, `If-Match`, 304 and 412 from the decision diagram. See
  [endpoints, routes and handlers](documentation/concepts/handlers.md).
- **Transactions and effects.** One unit of work for each request; effects run after the commit or through an
  outbox. See [units of work](documentation/concepts/units-of-work.md).
- **Negotiation.** JSON, forms, CBOR and XML codecs, languages and compression. See
  [codecs and content negotiation](documentation/concepts/negotiation.md).
- **Versions.** API versions, deprecation and sunset headers, and frozen snapshots. See
  [API versions](documentation/concepts/versions.md).
- **Conventions.** Pagination, filters, idempotency keys, rate limits, uploads, webhooks, authentication presets and
  background jobs, each with a test of its conventions.
- **Tooling.** `cadence create`, `cadence check`, `cadence dev` with hot reload and a trace explorer, OpenAPI
  export, lints, and a test kit that sends requests in memory.

## Packages

| Package | What it has |
|---|---|
| `cadence_contract` | The shared contracts: data, rules, issues, contracts and endpoints. A client can depend on it |
| `cadence` | The core: the decision engine, routes, codecs, units of work and effects |
| `cadence_test` | The test kit: `MkApp`, `MkRequest`, fakes, matchers and conformance suites |
| `cadence_cli` | The `cadence` command |
| `cadence_shelf` | Serve an app with shelf, on a local machine or in a container |
| `cadence_lambda` | Serve an app on AWS Lambda |
| `cadence_dart_frog` | Serve an app from a dart_frog project |
| `cadence_relic` | Serve an app with relic |
| `cadence_io` | The parts of a server that use `dart:io`, for each server adapter |
| `cadence_sql` | Postgres units of work: one transaction for each request |
| `cadence_aws` | DynamoDB, S3 and CloudWatch stores |
| `cadence_auth` | JWT, OIDC, API keys and HTTP Basic |
| `cadence_uploads` | Upload tickets and upload stores |
| `cadence_webhooks` | Incoming webhooks with signatures and provider presets |
| `cadence_cbor`, `cadence_xml` | The CBOR and XML codecs |
| `cadence_otel` | The OpenTelemetry export |
| `cadence_lints` | Lint rules, for example a handler that throws |
| `cadence_contract_gen`, `cadence_test_gen` | Code generators for contracts and for `Mk` and `Fake` classes |
| `cadence_treble` | The optional bridge to the [treble](https://github.com/axrs/treble) HTTP client |

The [examples](examples/) folder has a shop, a CQRS service and a showcase that runs on each runtime.

## Documentation

- [Getting started](documentation/getting-started/README.md): install cadence and serve the first request.
- [Concepts](documentation/concepts/README.md): the ideas behind the code.
- [The problem format](documentation/guides/problem-details.md): the error responses of a cadence API, for its
  authors and its clients.
- [The documentation home](documentation/README.md): each section, and a reading order.

## Working in this repository

This is a [pub workspace](https://dart.dev/tools/pub/workspaces): every package resolves its dependencies from the
root.

The checks are the tasks of `Taskfile.yml`. Install [task](https://taskfile.dev/installation) 3.55 or later. CI
calls the same tasks, one after the other:

```sh
task check                                  # every check; the analysis and the tests of each package run at the same time
task analysis                               # the format, the analysis, the imports and the workflows, with no tests
task test                                   # the tests of each package, and a summary
task test:package PACKAGE=packages/cadence  # the tests of one package
task --list                                 # each task
task lint                                   # DCM, only when you ask for it; needs a license; never on CI
```

Commit messages use only `feature`, `fix`, `chore`, `doc` and `test`.
[Writing the documentation](documentation/contributing/writing-docs.md) gives the rules of the pages.
