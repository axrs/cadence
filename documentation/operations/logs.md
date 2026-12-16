# Logs, the request logger and redaction

Write structured log lines from handlers, effects and jobs, get one summary line for each request, send the lines
to more than one place, and keep secrets out of them.

## When to use it

| You want | Use |
|---|---|
| A line about an event in a handler | `ctx.logger.info('note.read', fields: {...})` |
| One line for each request, with its status and duration | The summary line. It is on by default |
| JSON for a collector and text for a person | Two `LogOutput` values in a `LogPolicy` |
| No secrets in the logs | The `Redaction` of `Observability`. Do not log a secret yourself |

## Setup

Log from a handler with `ctx.logger`. The message is a short event name, so that you can count and search the
lines. Each value goes in a field:

<!-- sample: ../samples/lib/operations/logs.dart#handler -->
```dart
/// Gives a note, and writes one line to the log of the request.
final class LoggedNoteHandler extends ActionHandler<String> {
  /// Makes the handler.
  const LoggedNoteHandler(this.notes);

  /// The store.
  final NoteStore notes;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    final note = notes.notes[incoming];
    if (note == null) return Reply.fail(NotFound('note', id: incoming));
    // A short event name as the message, and each value in a field.
    ctx.logger.info('note.read', fields: {'noteId': incoming, 'length': note.text.length});
    return Reply.ok(Note.contract.of(note));
  }
}
```

Give the app the outputs. `cadence` imports no `dart:io`, so an output takes a function that writes one line:

<!-- sample: ../samples/lib/operations/logs.dart#outputs -->
```dart
/// JSON lines for a collector at `info`, and text lines for a person at `warn`. A text longer than 120 characters
/// is cut.
Observability observabilityOf({required LineWriter collector, required LineWriter person}) => Observability(
  logs: LogPolicy(
    outputs: [
      LogOutput(write: collector),
      LogOutput(write: person, format: .text, minLevel: .warn),
    ],
  ),
  redaction: const Redaction.standard(maxValueLength: 120),
);
```

On a server, `cadence_io` gives `LogOutputs.stdout()`, `.stderr()` and `.file(path)`. The operator chooses the
file. A file that does not open gives a `Fail`, and the server does not start:

<!-- sample: ../samples/lib/operations/logs.dart#server -->
```dart
/// The logs of a server: JSON lines on the standard output, and the warnings in a file that the operator chooses.
///
/// If the file does not open, the result is a `Fail`. Then the server does not start.
Checked<Observability> serverObservability(Map<String, String> environment) =>
    LogOutputs.file(environment['NOTES_WARN_LOG'] ?? 'logs/warnings.log', minLevel: .warn).map(
      (warnings) => Observability(logs: LogPolicy(outputs: [LogOutputs.stdout(), warnings])),
    );
```

## The lines

The same line in each `LogFormat`:

```text
{"time":"2026-12-08T10:15:00.123Z","level":"info","message":"note.read","requestId":"req_7","method":"GET","path":"/notes/nte_1","endpoint":"GetNote","noteId":"nte_1"}
2026-12-08T10:15:00.123Z INFO  req_7 GET /notes/nte_1 note.read noteId=nte_1
time=2026-12-08T10:15:00.123Z level=info message=note.read requestId=req_7 method=GET path=/notes/nte_1 noteId=nte_1
```

| Field | On |
|---|---|
| `time` (RFC 3339, UTC, milliseconds), `level`, `message` | Each line |
| `requestId`, `traceId`, `spanId`, `method`, `path`, `routeTemplate`, `endpoint`, `version` | Each line through `ctx.logger` |
| `effect`, `attempt` | Each line of an effect handler, with the fields of its request |
| `job`, `jobId`, `attempt` | Each line of a job handler |

A field of a line cannot replace a field of the request.

## The summary line

After each request, the engine writes one summary line, for example `200 at to_content`, with `status`,
`terminalNode` and `durationMs`.

| Status | Level |
|---|---|
| `2xx`, `3xx` | `info` |
| `401`, `403`, `409`, `400`, `422` | `info`: a routine refusal. Set `logBadRequests: true` to log `400` and `422` at `warn` |
| Each other `4xx` | `warn` |
| `5xx` | `error`, with the full trace of the request in the field `trace` |

## Options

| Option | Default | What it does |
|---|---|---|
| `LogOutput(write:, format:, minLevel:)` | `print`, `LogFormat.jsonl`, `LogLevel.info` | One place for the lines |
| `LogPolicy(outputs:, summary:, logBadRequests:)` | One JSONL output, `true`, `false` | The outputs and the summary line |
| `LogPolicy.json(write:)` | `print` | One JSONL output |
| `Redaction.standard(extraHeaders:, extraQueryParams:, headerMatchers:, queryParamMatchers:, maxValueLength:)` | No extra names, no matchers, 256 | What the redaction removes in addition to the standard names, and the longest text |
| `Redaction.standard(headers:, queryParams:)` | The standard names | Names that replace the standard names |

The levels are `trace`, `debug`, `info`, `warn`, `error` and `fatal`, the six severities of OpenTelemetry. A logger
never throws.

## Redaction

One redaction pass runs before each sink: the logs, the traces, the spans and the explorer.

| Value | What the pass does |
|---|---|
| The headers `authorization`, `proxy-authorization`, `cookie`, `set-cookie`, `x-api-key`, the webhook signatures and `cadence-debug` | Removes the value, and keeps the name |
| The query parameters `token`, `code`, `signature` and `key`, with these exact names | Removes the value |
| A header or a query parameter that a `NameMatcher` of `headerMatchers` or `queryParamMatchers` finds | Removes the value |
| Each cookie | Removes the value |
| A `SensitiveField` of a contract, at any depth | Removes the received value from each issue |
| Each text longer than `maxValueLength` | Cuts it, and keeps the length: `abc… (300 characters)` |

> **Warning:** The pass compares the full name of a query parameter. It does not remove the value of
> `access_token`, `api_key`, `client_secret` or `password`. Add each name of your app that holds a secret:
> `Redaction.standard(extraQueryParams: {'access_token', 'api_key'})`. The names of `queryParams:` and `headers:`
> replace the standard names, so do not give them to add a name.

A `NameMatcher` finds a family of names:

| Matcher | Finds |
|---|---|
| `NameMatcher.exact('access_token')` | `access_token` and `Access_Token`; the case does not matter |
| `NameMatcher.prefix('x-secret-')` | Each name that starts with `x-secret-` |
| `NameMatcher.suffix('_token')` | Each name that ends with `_token`, for example `id_token` |
| `NameMatcher.custom(isSecret)` | Each name for which your function gives `true`. If it throws, the value is removed |

Give a top-level function to `NameMatcher.custom`, so that the redaction stays `const`. `expectRedacted` sends one
sample name for each exact, prefix and suffix matcher. It cannot guess a name for a custom matcher, so test that
function on its own.

The pass does not know the meaning of the fields that you log. Do not put a secret in a field of `ctx.logger`.
`expectRedacted` sends a canary in each secret place, and fails if a log line or a trace has it.

## Tests

`MkApp` keeps the records in `app.logs`: `expect(app.logs, contains(hasLog(message: 'note.read')))`. To test the
outputs, give `observability:` with your own writers:

<!-- sample: ../samples/test/operations_logs_test.dart#test -->
```dart
test('each line has the fields of the request, then a summary line', () async {
  await app.send(MkRequest.get('/notes/nte_1'));
  final lines = [for (final line in collector) jsonDecode(line) as Map<String, Object?>];
  expect(lines.first, allOf(containsPair('message', 'note.read'), containsPair('noteId', 'nte_1')));
  expect(lines.first, allOf(containsPair('requestId', 'req_1'), containsPair('endpoint', 'GetNote')));
  expect(lines.last, allOf(containsPair('status', 200), containsPair('message', '200 at to_content')));
  expect(person, isEmpty); // Nothing at `warn` or more.
});

test('a 404 is not routine, so the person gets the summary line too', () async {
  await app.send(MkRequest.get('/notes/nte_9'));
  expect(person.single, contains('404'));
});
```

## Limits

- `LogOutputs.file` does not rotate the file. Use the tools of the platform, for example `logrotate`.
- The logs have no bodies of requests or responses.
- An error outside the engine, for example in a shelf middleware, is not in the logs of the app. `startShelf` and
  `serveShelf` write it and its stack trace to `err`, the standard error by default, and the client gets a `500`.
- Shelf does not accept a query with an escape that is not UTF-8, for example `?q=%FF`. The shelf server gives a
  `400` before the engine sees the request, so the request has no log line.
