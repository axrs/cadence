# Checked, issues and problems

How cadence reports what went wrong: functions give `Checked` and never throw, every issue comes back at once, and
the app turns the issues into one problem response.

## The idea

- **`Checked<T>`** is the result of an operation that can fail. It is a `Pass` with a value, or a `Fail` with
  issues. The public functions of cadence give `Checked` and do not throw, so a failure is a value that the code
  must look at.
- An **issue** is one problem: its kind, where it is, and what the code saw. A `Fail` always has one issue or more,
  in an `Issues`.
- A **kind** says what the problem is, with a stable code such as `cadence.too_small`, a status, and its params.
  cadence has kinds for the HTTP problems. An app adds its own kinds as `DomainIssue`s.
- A **problem document** is the body of an error response: RFC 9457 problem details, with an `issues` list.

A function that can fail gives `Checked`:

<!-- sample: lib/concepts/checked.dart#parse-port -->
```dart
/// Gives the port in [text], or a `Fail` with each issue. This function does not throw.
Checked<int> parsePort(String text) {
  final port = int.tryParse(text);
  if (port == null) {
    return Fail(Issues.of(Issue(const InvalidFormat(Format.pattern('port')), at: .root)));
  }
  if (port > 65535) {
    return Fail(Issues.of(Issue(const TooLarge(Bound(measure: .value, limit: 65535)), at: .root)));
  }
  return Pass(port);
}
```

The code reads the result with a `switch`. Dart checks that both cases are there:

<!-- sample: lib/concepts/checked.dart#describe -->
```dart
/// Gives a text for the [result] of [parsePort].
String describe(Checked<int> result) => switch (result) {
  Pass(:final value) => 'port $value',
  Fail(:final issues) => 'issues: ${issues.map((issue) => issue.code).join(', ')}',
};
```

## Chains

`map` changes the value of a `Pass`, and `andThen` starts the next operation that can fail. A `Fail` goes through
the chain with its issues, and the later steps do not run:

<!-- sample: lib/concepts/checked.dart#chain -->
```dart
/// Gives the address of a local server on the port in [text]. A [Fail] of [parsePort] stops the chain.
Checked<Uri> localServer(String text) =>
    parsePort(text).map((port) => Uri(scheme: 'http', host: 'localhost', port: port));
```

| Method | Use |
|---|---|
| `map` | Change the value of a `Pass` |
| `andThen` | Start the next operation that gives `Checked` |
| `flatMap` | The same as `andThen`, for an operation that gives a `Future` |
| `mapIssues` | Change the issues of a `Fail`, for example to put them under a pointer |
| `recover` | Change an expected `Fail` into a value |
| `valueOr`, `valueOrNull`, `issuesOrNull` | Read the result |
| `Checked.both`, `Checked.all`, `Checked.every` | Combine results, with the issues of each `Fail` |

## Every issue at once

A user who sends a form wants to see each mistake, not only the first. cadence collects issues: the request
contract reads the path, the query, the headers and the body, and gives the issues of all four parts together.
`App.build` gives every startup issue in one `Fail`. Your code does the same with `Checked.every` and
`Checked.all`:

<!-- sample: lib/concepts/checked.dart#every -->
```dart
/// Checks a change of the text of the note [noteId]. The result has each issue, not only the first.
Checked<void> checkEdit(String noteId, {required bool locked, required String text}) => Checked.every([
  if (locked) Fail(Issues.single(NoteLocked(noteId))),
  if (text.isEmpty) Fail(Issues.single(const TooSmall(Bound(measure: .length, limit: 1)), at: IssuePath.body / 'text')),
  if (text.length > 280)
    Fail(Issues.single(const TooLarge(Bound(measure: .length, limit: 280)), at: IssuePath.body / 'text')),
]);
```

## Where an issue is

Each issue has a **source**, the part of the request or of the server that it is about: `path`, `query`,
`header`, `cookie` or `body` for the request, and `auth`, `resource`, `store`, `upstream` or `internal` for the
other parts. An issue in the request has a **pointer**, an RFC 6901 JSON Pointer such as `/body/items/0/sku`, made
with `IssuePath.body / 'items' / 0 / 'sku'`. The pointer of a nested contract is put under its parent, so the
pointer always starts at the request.

An issue can also have a **hint**: `DidYouMean`, `Expected`, `AllowedValues`, `Because`, `RetryAfter` or
`AvailableIn`. A client can show it next to the field.

## Domain issues

A kind of the app is a `DomainIssue`, with a `static const info` that gives its code and its status:

<!-- sample: lib/concepts/checked.dart#domain -->
```dart
/// The note is locked, so nobody can change it. Clients get the code `notes.locked`.
final class NoteLocked extends DomainIssue {
  /// Makes the kind for the note [noteId].
  const NoteLocked(this.noteId);

  /// The public description of this kind: its code and its status.
  static const info = IssueInfo<NoteLocked>('notes.locked', status: 409);

  /// The id of the locked note.
  final String noteId;

  @override
  IssueInfo<NoteLocked> get descriptor => info;

  @override
  Map<String, Object?> get params => {'noteId': noteId};
}
```

Give the code a prefix of the app, such as `notes.`: the codes that start with `cadence.` are the kinds of cadence.
The kind goes in the contracts package, and the endpoint lists it in `issues:`, so a client can read the code and the
params. For a [Dart client](../clients/dart-client.md#handle-the-issues-of-your-domain) that gets the kind itself
back, mark the class with `@IssueCode`, and the generator writes the `info`. To give it a message, extend
`EnglishIssueMessages`. Without a message, the kind gets the title of its status.

## The status

A handler gives the issues with `Reply.fail(kind)`, `Reply.reject(issues)` or `Reply.from(checked, ...)`. The
engine then chooses one status for all of them:

1. If an issue is internal, the status is 500. If each internal issue came from an upstream system, it is 502.
2. Only the issues with the severity `error` decide.
3. The issue of the earliest node of the [decision diagram](request-flow.md) wins.

Thus a locked note with an empty text gives 422, not 409: the request contract (422) comes before a conflict (409)
in the diagram. A locked note with a correct text gives 409. A handler can give a status with
`Reply.reject(issues, status: ...)`.

## The problem document

<!-- sample: lib/concepts/checked.dart#problem -->
```dart
/// Gives the problem document of the [issues], as the app sends it to a client.
Map<String, Object?> problemOf(Issues issues) => Problem.toData(issues, requestId: 'req_1');
```

For the two issues of `checkEdit`, the document is:

```json
{
  "type": "about:blank",
  "title": "The request cannot be processed",
  "status": 422,
  "requestId": "req_1",
  "issues": [
    {
      "code": "notes.locked",
      "source": "resource",
      "message": "The request conflicts with the current state",
      "params": { "noteId": "nte_1" }
    },
    {
      "code": "cadence.too_small",
      "source": "body",
      "pointer": "/body/text",
      "message": "Must be at least 1 character",
      "params": { "measure": "length", "limit": 1, "inclusive": true }
    }
  ]
}
```

The media type is `application/problem+json`, or `application/problem+cbor` if the app has the codec of `cadence_cbor`
and the client asks for CBOR. The message comes from the `IssueMessages` of the language of the client. The code, the
pointer and the params do not change with the language, so a client reads those.

### The namespace of the codes

The codes of the framework start with `cadence.`. Give `App.build` a `namespace`, and the problems have that name in
place of `cadence`: with `namespace: 'notes'`, the client gets `notes.too_small`. The codes of your domain kinds do
not change. The `cadence` command reads the namespace from the app, so `cadence.yaml` does not need it. The build
fails for a namespace that is not a lowercase name, and for a code of the framework that the namespace makes the same
as the code of a domain kind.

## Visibility

Some kinds are **internal**: for example `Unexpected` from the safety net, and `ContractViolation` when a response
does not agree with its contract. The client of an internal issue sees only one issue, `cadence.internal`, with
500. The log and the trace keep the full issue, with its cause. A thrown exception thus never shows its message or
its stack to a client.

## How it fits

- [The request flow](request-flow.md): the node that gives each status.
- [The architecture](architecture.md): where the contracts and the kinds go.
- [Contracts](contracts.md): the rules of a contract make most of the issues of a request.

## Where to use it

- [The problem format](../guides/problem-details.md): what a client reads in a problem document.
- The [testing](../testing/README.md) section checks the issues of a response.
