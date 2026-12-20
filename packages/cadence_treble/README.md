# cadence_treble

The optional bridge between cadence and the [treble](https://pub.dev/packages/treble) HTTP client. A Dart or Flutter
client calls a cadence API with the contracts of the API, and reads each problem back as its issue kinds. No other
cadence package depends on treble.

## What it does

- **`CadenceClient`.** Calls the endpoints of an API through treble: `endpoint.call(client, incoming)` makes the
  request from the contract, and reads each problem back as the issue kinds of the server.
- **Conversions.** The headers, the methods and the bodies of cadence and treble, in both directions.
- **Tests.** The package [`cadence_treble_test`](../cadence_treble_test/README.md) has the test tools of the
  bridge.

## Install

Add the package to the dependencies of the service:

```yaml
dependencies:
  cadence_treble: ^1.0.0
```

The package is not on pub.dev yet. Until then, `pubspec_overrides.yaml` gives the path of a checkout: see
[Add a package of cadence](../../documentation/getting-started/installation.md#add-a-package-of-cadence). After that,
`dart pub add cadence_treble` adds it.

## Example

Make a client of an API:

<!-- sample: ../../documentation/samples/lib/clients/notes_client.dart#client -->
```dart
/// The kinds that each call can give: the kinds of cadence, and the kind that an interceptor of the server gives.
///
/// A call also knows the kinds that its endpoint declares.
final notesIssues = IssueCatalog.standard().withDomain([AppTooOld.info]);

/// The client of the notes API at [base]. The [wire] sends the requests, for example a wire of treble.
CadenceClient notesClient(Uri base, treble.Wire wire) => CadenceClient(
  api: treble.Api(base: base, wire: wire),
  issues: notesIssues,
);
```

Handle each issue of the domain of the API. The builder `client_responses` of `cadence_contract_gen` writes
`createNoteTyped` and the sealed type `CreateNoteIssue`, so the compiler finds an issue with no case:

<!-- sample: ../../documentation/samples/lib/clients/notes_client.dart#messages -->
```dart
/// Gives the text that the form shows for the [issue]. The switch has a case for each issue that `createNote` declares.
String messageOf(CreateNoteIssue issue) => switch (issue) {
  CreateNoteTextTaken(kind: TextTaken(:final text)) => 'You already have the note "$text".',
  CreateNoteNotebookFull(kind: NotebookFull(:final limit)) => 'The notebook is full. Its limit is $limit notes.',
  CreateNoteOtherIssue(issue: Issue(kind: AppTooOld())) => 'Update the app to save notes.',
  CreateNoteOtherIssue(:final issue) => 'The server refused the note (${issue.code}).',
};

/// Saves a note, and gives the text to show at each field, by its pointer. If the map is empty, the note is saved.
///
/// The key of a text for the full form is the empty text.
Future<Map<String, String>> saveNote(CadenceClient client, String text) async {
  final result = await createNoteTyped(client, IncomingCreateNote(Note(text)));
  return switch (result) {
    treble.Ok(value: NoteCreated()) => const {},
    treble.Ok(value: CreateNoteProblem(:final issues)) => {
      for (final typed in issues) typed.issue.pointer ?? '': messageOf(typed),
    },
    treble.Err() => const {'': 'The server gave no answer. Try again.'},
  };
}
```

See [Handle the issues of your domain](../../documentation/clients/dart-client.md#handle-the-issues-of-your-domain).
[example/README.md](example/README.md) has one more example.

## The conversions

| cadence | treble |
|---|---|
| `Headers` | `Headers` |
| `HttpMethod` | `HttpMethod` (also `TRACE`, `CONNECT` and `QUERY`, with no constant) |
| `StatusClass` | `StatusClass` |
| `EncodedBody` | `EncodedBody` (the same bytes or stream, not a copy) |

A typed call sends an incoming value to an `Endpoint` and reads the response with its contracts:

<!-- sample: ../../documentation/samples/lib/packages/cadence_treble.dart#typed -->
```dart
final client = CadenceClient(
  api: treble.Api(base: Uri.parse('https://notes.example'), wire: wire),
);
final result = await fetchNote(client, const IncomingFetchNote('nte_1'));
switch (result) {
  case treble.Ok(value: Answered(:final Note body)):
    show(body);
  case treble.Ok(value: ProblemResponse(:final issues)):
    showIssues(issues);
  case treble.Ok(value: Answered() || NoBody()):
    break;
  case treble.Err(:final failure):
    offline(failure);
}
```

The client gives each issue its typed kind, sends an idempotency key for each idempotent endpoint, and retries
when a repeat is safe:

<!-- sample: ../../documentation/samples/lib/packages/cadence_treble.dart#options -->
```dart
final client = CadenceClient(
  api: api,
  issues: IssueCatalog.standard().withDomain([AppTooOld.info]),
  retry: const ClientRetry.standard(maxAttempts: 3),
  onUnauthorized: () => auth.refresh(),
);
```

In a handler, `ctx.timeouts()` ends a call before the deadline of the request:

<!-- sample: ../../documentation/samples/lib/packages/cadence_treble.dart#deadline -->
```dart
final rates = await api.get('/rates', timeouts: ctx.timeouts()).checked(service: 'rates');
```

In a test, the package [`cadence_treble_test`](../cadence_treble_test/README.md) runs the client against the real
handlers, or gives `MkWire` answers that the server can give:

<!-- sample: ../../documentation/samples/test/packages/cadence_treble_test.dart#testing -->
```dart
final client = CadenceClient(
  api: treble.Api(base: Uri.parse('https://notes.test'), wire: mkApp.wire),
);
wire.next(CadenceAnswer.problem(409, [Issue(const TextTaken('Buy milk'), at: IssuePath.body / 'text')]));
```

An outbound call gives a `Checked`, with one issue for a failure:

<!-- sample: ../../documentation/samples/lib/packages/cadence_treble.dart#outbound -->
```dart
final Checked<Note> note = await api
    .get('/notes/$id')
    .andThen((response) => response.json.decode(readNote))
    .checked(service: 'notes');
```

| treble failure | cadence issue | Status |
|---|---|---|
| `TimeoutFailure` | `UpstreamTimedOut` | 504 |
| `CancelledFailure` | `DeadlineExceeded` | 504 |
| `ConnectionFailure`, `InsecureRequestFailure` | `UpstreamFailed` | 502 |
| `StatusFailure` with `429` or `503` | `UpstreamUnavailable` with the wait of `Retry-After` | 503 |
| Another `StatusFailure` | `UpstreamFailed` with the upstream status | 502 |
| `DecodeFailure` | `ContractViolation`, direction `upstream` | 502 |
| any other | `Unexpected` | 500 |

## Its place in the packages

- It depends on `cadence`, `cadence_contract` and `treble`. It does not depend on `cadence_test`, so a client of the
  bridge does not get the test tools.
- It and `cadence_treble_test` are the only cadence packages that import `treble`.

`dart run tool/check_imports.dart` checks the rules of the packages. See
[Packages](../../documentation/reference/packages.md).

## Documentation

- [The Dart client](../../documentation/clients/dart-client.md) and
  [Shared contracts](../../documentation/clients/shared-contracts.md)
- [Flutter](../../documentation/clients/flutter.md)
