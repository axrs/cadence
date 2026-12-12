# cadence

A framework for HTTP services in Dart. You write a handler one time, and it runs unchanged on a local server
(shelf), on AWS Lambda, on dart_frog and on relic. Each request follows the HTTP decision diagram, so the status of
each response comes from one set of rules, and each request has a trace that tells why.

> **Status: pre-release.** The API can change before 1.0, and the packages are not on pub.dev yet. Until they are,
> [install the command from a checkout](documentation/getting-started/installation.md).

cadence needs [Dart](https://dart.dev/get-dart) 3.11 or later: each package says `sdk: ^3.11.0`.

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
    null => Reply.fail(NotFound('note', id: incoming)),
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

cadence is a set of packages: `cadence_contract` for the contracts that a client shares, `cadence` for the core,
`cadence_test` for the tests, `cadence_cli` for the `cadence` command, and one package for each runtime, store,
codec and convention. [The package reference](documentation/reference/packages.md) lists each package, what it has
and what it depends on; `tool/gen_reference.dart` writes it from the code. To choose the packages of a service, see
[Which packages do I need](documentation/getting-started/installation.md#which-packages-do-i-need).

The [examples](examples/) folder has a shop, a CQRS service and a showcase that runs on each runtime.

## Documentation

- [Getting started](documentation/getting-started/README.md): install cadence and serve the first request.
- [Concepts](documentation/concepts/README.md): the ideas behind the code.
- [The problem format](documentation/guides/problem-details.md): the error responses of a cadence API, for its
  authors and its clients.
- [The documentation home](documentation/README.md): each section, and a reading order.

## Working in this repository

This is a [pub workspace](https://dart.dev/tools/pub/workspaces): every package resolves its dependencies from the
root. It needs Dart 3.11 or later, as each package does.

The checks are the tasks of `Taskfile.yml`. Install [task](https://taskfile.dev/installation) 3.55 or later. CI
calls the same tasks, one after the other:

```sh
task check                                  # every check; the analysis and the tests of each package run at the same time
task analysis                               # the format, the analysis, the imports, the style, the workflows and the STE warnings, with no tests
task test                                   # the tests of each package, and a summary
task test:package PACKAGE=packages/cadence  # the tests of one package
task --list                                 # each task
task lint                                   # DCM, only when you ask for it; needs a license; never on CI
task clones                                 # the duplicate code that clonescope finds, only when you ask for it; never on CI
```

Commit messages use only `feature`, `fix`, `chore`, `doc` and `test`.
[Contributing](documentation/contributing/README.md) has the rules of the code and of the documentation:
[Writing the code](documentation/contributing/writing-code.md) gives the rules of the code and the style check, and
[Writing the documentation](documentation/contributing/writing-docs.md) gives the rules of the pages.
