# Writing the code

How code in cadence is shaped, why, and how the style check keeps it so. This page describes cadence 0.1, a
pre-release.

The rules are in [GUIDELINES.md](../../GUIDELINES.md); this page links to each section and does not copy it.
[AGENTS.md](../../AGENTS.md) has the rules of the workflow and the rules that come from the design (no throwing,
collect every issue, the dependency rules).

## The rules

| Section of GUIDELINES.md | The rule in short | Why |
|---|---|---|
| [Public functions are a list of named steps](../../GUIDELINES.md#public-functions-are-a-list-of-named-steps) | A public function reads as a short list of calls to private, named steps | A reader learns what a function does from its outline, and reads a step only to learn how |
| [Functions are small and do one thing](../../GUIDELINES.md#functions-are-small-and-do-one-thing) | One thing for each function, and a body of 20 lines or fewer | A small function has one reason to change, and fits on a screen |
| [Prefer small pure functions](../../GUIDELINES.md#prefer-small-pure-functions) | The I/O stays in a few steps at the edges; the steps between them are pure | A pure step needs no fakes in a test |
| [Argument order](../../GUIDELINES.md#argument-order) | Dependencies first, then the context, then the data; at most three positional arguments | The older arguments can be bound once, and the function becomes a step |
| [Make illegal states unrepresentable](../../GUIDELINES.md#make-illegal-states-unrepresentable) | A sealed type with one subtype for each case, and an exhaustive `switch` | A wrong combination does not compile |
| [Immutable by default](../../GUIDELINES.md#immutable-by-default) | Final fields, no setters, unmodifiable collections | A value that cannot change needs no defensive copies |
| [Strive for no `dynamic`, no unchecked casts and no `!`](../../GUIDELINES.md#strive-for-no-dynamic-no-unchecked-casts-and-no-) | Patterns instead of `as` and `!`; `dynamic` only at a boundary | The analyzer checks what a pattern proves |
| [Guard clauses and early return](../../GUIDELINES.md#guard-clauses-and-early-return) | The special cases return first; no `else` after a `return` | The main path has no indentation |
| [Command–query separation](../../GUIDELINES.md#commandquery-separation) | A function answers or changes, not both | A question is safe to ask twice |
| [Expressions over accumulation](../../GUIDELINES.md#expressions-over-accumulation) | A `switch` expression or a collection literal instead of a variable that a loop fills | The value is built in one place |
| [Names that reveal intention](../../GUIDELINES.md#names-that-reveal-intention) | Names say what a thing means; sibling packages use the same names | A reader who knows one package knows its siblings |
| [Named constants, no magic numbers](../../GUIDELINES.md#named-constants-no-magic-numbers) | A number with a meaning has a name, next to its owner | The name says why the number is right |
| [Talk to the nearest object](../../GUIDELINES.md#talk-to-the-nearest-object) | No chains through other objects | A caller depends on one type, not four |
| [Composition over inheritance](../../GUIDELINES.md#composition-over-inheritance) | Small interfaces, `final` classes, dependencies through the constructor | Small parts combine; a base class with hooks couples them |
| [Small files and classes](../../GUIDELINES.md#small-files-and-classes) | One public type for each file; about 300 lines and ten public members at most | A large file or class is a sign to split |
| [Shared code between packages](../../GUIDELINES.md#shared-code-between-packages) | Hoist code that must agree; keep apart code that only looks the same | One copy cannot drift, and a thin sibling is easy to read |
| [Comments](../../GUIDELINES.md#comments) | A comment says why, in ASD-STE100 | The code says what |
| [Tests](../../GUIDELINES.md#tests) | One behaviour for each test, no logic, 20 lines | A failed test names the behaviour that broke |

The public callbacks of the handler lifecycle keep the value first, for example
`handle(incoming, ctx)`. See the exceptions in [Argument order](../../GUIDELINES.md#argument-order).

## A function as a list of steps

The samples on this page come from the code of cadence. The docs check compares each sample with its region in the
source, so a sample cannot drift from the code.

A public function is the outline. Each step is a private function whose name says what it does, and the value from
the step before is its last argument. `idempotencyFingerprint` builds the canonical Data of the request, writes it,
and hashes the text:

<!-- sample: ../../packages/cadence/lib/src/idempotency/idempotency_fingerprint.dart#steps -->
```dart
String idempotencyFingerprint(Endpoint<Object?> endpoint, RequestParts parts, {String? version}) {
  final text = StringBuffer();
  _write(text, _canonicalData(endpoint, parts, version: version));
  return sha256.convert(utf8.encode(text.toString())).toString();
}
```

A step that reads untyped data uses a pattern, not `as`, `dynamic` or `!`. `TraceFacts.apiVersion` reads a note of
the trace:

<!-- sample: ../../packages/cadence/lib/src/trace/trace_facts.dart#pattern -->
```dart
/// The API version of the request, from the note `version`. If there is no note, the app has one version: `1`.
String get apiVersion => switch (notesOf('version').lastOrNull) {
  {'version': final String version} => version,
  _ => '1',
};
```

A step returns early for each special case, and the main path comes last, with no `else`. `RangeAsked._specsOf`
reads the `Range` header:

<!-- sample: ../../packages/cadence/lib/src/reply/range_asked.dart#guard -->
```dart
/// Gives the specs of the ranges of the header [text], with no empty spec. Gives `null` if the header is not a
/// header of `bytes`.
static List<String>? _specsOf(String? text) {
  if (text == null) return null;
  final equals = text.indexOf('=');
  if (equals < 0 || text.substring(0, equals).trim().toLowerCase() != 'bytes') return null;
  return [
    for (final spec in text.substring(equals + 1).split(','))
      if (spec.trim().isNotEmpty) spec.trim(),
  ];
}
```

## Types and values

A sealed type gives each case only its own data. The answer to a `Range` header is `RangeAsked`, and each subclass
holds what its response needs:

<!-- sample: ../../packages/cadence/lib/src/reply/range_asked.dart#sealed -->
```dart
/// No range: the response has the whole body.
final class WholeBody extends RangeAsked {
  /// Makes the answer.
  const WholeBody();
}

/// One range of the body: the response is a `206` with `Content-Range`.
final class OneRange extends RangeAsked {
  /// Makes the answer for the [range].
  const OneRange(this.range);

  /// The range, inside the body.
  final ByteRange range;
}

/// Two or more ranges of the body: the response is a `206` with `multipart/byteranges`.
final class ManyRanges extends RangeAsked {
  /// Makes the answer for the [ranges].
  const ManyRanges(this.ranges);

  /// The ranges, inside the body. They are sorted by their start, and they do not overlap or touch.
  final List<ByteRange> ranges;
}

/// A range that is not in the body: the response is a `416`.
final class RangeNotInBody extends RangeAsked {
  /// Makes the answer.
  const RangeNotInBody();
}
```

The `switch` of `_ranged` in [byte_ranges.dart](../../packages/cadence/lib/src/reply/byte_ranges.dart) has a case
for each subclass, so a new subclass does not compile until the `switch` handles it.

A collection literal builds a value at once, instead of a variable that `add` calls fill. A null-aware element leaves
out a key with no value:

<!-- sample: ../../packages/cadence/lib/src/admin/health_check.dart#expression -->
```dart
/// The Data of the result: `healthy`, `message` if there is one, and `duration` in milliseconds.
Map<String, Object?> toData() => {
  'healthy': health.isHealthy,
  'message': ?health.message,
  'duration': duration.inMicroseconds / Duration.microsecondsPerMillisecond,
};
```

## The style check

`tool/check_style.dart` reads the Dart files of `packages/*/lib` with `package:analyzer`. It skips the generated
files (`.g.dart`, `.freezed.dart`, `.mocks.dart`), the tests, the examples and the samples. `task analysis` and
`task check` run it, and so does CI.

### What fails

A finding of these rules fails the check, unless the baseline has it:

| Rule | Finding | Value in the baseline |
|---|---|---|
| `positional-parameters` | A function, method or constructor with more than three positional parameters, optional ones and `this.x` included | The number of positional parameters |
| `function-length` | A body of more than 20 lines, counted as [GUIDELINES.md](../../GUIDELINES.md#functions-are-small-and-do-one-thing) says: from the line after `{` or `=>` to the line before `}` (or the line of the `;`), blank lines and comments included | The number of lines |
| `setter` | A setter, at the top level or in a type | 1 |
| `mutable-field` | An instance field that is not `final` or `const`, `late` fields included | 1 |
| `else-after-return` | An `else` after a branch that is a `return`, or a block that ends in one. Each `else` of an `else if` chain counts | The number of them in the function |

### What only warns

These rules give a count in the report and never fail, because [GUIDELINES.md](../../GUIDELINES.md#strive-for-no-dynamic-no-unchecked-casts-and-no-)
asks to strive for none, not to remove each one:

| Rule | Finding |
|---|---|
| `dynamic` | Each use of the type `dynamic`, counted for each file |
| `null-assertion` | Each `!` operator after a value, and each `!` pattern, counted for each file. The `!` of "not" does not count |
| `file-length` | A file of more than 300 lines |
| `public-members` | A class, mixin, enum, extension or extension type with more than ten public member names. A field, method, getter, setter or operator counts; a getter and its setter count once; constructors do not count |

### Run it

```sh
task style                # the check: fails on a finding that is not in the baseline
task style -- --update    # writes the baseline again from the code
```

The report gives the count of each rule, then one line for each package. After it, the check lists each finding
that the baseline does not have, and each stale entry.

### The baseline

`tool/style_baseline.json` lists each known finding of a rule that fails. An entry has the file, the qualified name
of the declaration and the rule, with the value that the check measured:

```json
{
  "packages/cadence/lib/src/app/app.dart": {
    "App._attempt": {
      "function-length": 182,
      "positional-parameters": 6
    }
  }
}
```

A qualified name is `Type.member`: `App.new` for an unnamed constructor, `App.named` for a named one, `A.x=` for a
setter, `outer.inner` for a local function, `extension on int.name` for a member of an unnamed extension. A second
declaration with the same name in a file gets `@2`. The entry has no line number, so it stays correct when other code
of the file moves.

| What the check finds | Result |
|---|---|
| A finding with no entry | Fails. Change the code |
| A finding with a larger value than its entry | Fails. The function grew; make it smaller |
| A finding with a smaller value than its entry | Passes, with a note |
| An entry with no finding: the function is fixed, renamed or moved | Fails as stale. Run `task style -- --update` |

The baseline only gets smaller. A piece that fixes a finding runs `task style -- --update` and commits the smaller
baseline. Do not run `--update` to add a new finding, except for an exception that stays (see below).

### Exceptions that stay

Some code is clearer as it is. There is no `ignore` comment for the style check: an exception stays as an entry of
the baseline, and this section gives the reason for each kind. Each entry of `tool/style_baseline.json` is of one of
these kinds.

| Rule | Entries | Kind | Why it stays | Example |
|---|---|---|---|---|
| `mutable-field` | 118 | The private state of an object with a lifecycle: a counter, a cache, a lease, a phase of a unit of work, the position of a reader, the loop of a worker | The object owns the change, and its methods are the only way to read or change the state. A new object for each change would copy the state and hide the owner | [`Counter._count`](../../packages/cadence/lib/src/telemetry/registry/registry_metrics.dart), [`JwksCache._expiresAt`](../../packages/cadence_auth/lib/src/jwks_cache.dart), `_TransactionWork.state` in [unit_of_work.dart](../../packages/cadence/lib/src/work/unit_of_work.dart) |
| `mutable-field` | (of the 118) | The state of a fake of `cadence_test` that a test reads and sets | A test arranges the state of the fake directly, as a real store keeps it in its rows | [`FakeJob`](../../packages/cadence_test/lib/src/fake_job_store.dart), `FakeWork.state` |
| `function-length` | 19 | An exhaustive `switch` with one short line for each case | The cases are one table. Split, they are harder to compare, and the analyzer still checks that each case is there | [`_keyOf`](../../packages/cadence_contract/lib/src/message_key.dart), `EnglishIssueMessages.message`, `Issues._node`, `_write` of the idempotency fingerprint |
| `function-length` | (of the 19) | A scanner of bytes or characters, with its state in the local variables of one loop | The state of the loop is one unit. Steps would pass it back and forth | `JsonCodec._scan`, `_skip` of [byte_ranges.dart](../../packages/cadence/lib/src/reply/byte_ranges.dart) |
| `function-length` | (of the 19) | A builder of fixed data: an event of AWS, the bytes of a file, the metrics of a request, a part of the OpenAPI document | The body is one literal that lists the fields of a format. It has no logic to split | `MkEvents._v2`, `_png` of `mk_file.dart`, `StandardMetrics.ofRequest`, `openApiVersioning` |
| `function-length` | (of the 19) | `App.build`, and the constructors of `MkApp` that give their named arguments to it | `App.build` lists each startup check in one place. `MkApp.new`, `MkApp.of` and `_make` only pass on the many named arguments | [`App.build`](../../packages/cadence/lib/src/app/app.dart) |
| `positional-parameters` | 13 | `describeMismatch` of a matcher of `cadence_test` | `package:matcher` fixes the four parameters of `Matcher.describeMismatch` | [`_HasIssue.describeMismatch`](../../packages/cadence_test/lib/src/issue_matchers.dart) |
| `setter` | 1 | A setter that an interface of the Dart SDK requires | `Socket` has the setter `encoding`, so its implementation must have it | `_ProxiedSocket.encoding=` in [proxied_socket.dart](../../packages/cadence_server/lib/src/proxied_socket.dart) |

The rules that only warn need no entry. The counts after a later change are these:

| Rule | Count | Where it stays |
|---|---|---|
| `dynamic` | 2 | Structural checks of `cadence_test` that accept a type that they cannot import, for example a mock of treble. A `try` catches a missing member |
| `null-assertion` | 400 | A `!` after a check that the analyzer cannot follow, for example a value of a map after `containsKey`, or the bytes of a body that the step before read |
| `file-length` | 16 | A file that holds one type and its private steps, for example a codec or a contract of the request. A split moves the steps away from the type that uses them |
| `public-members` | 104 | A type whose members are its API, for example a matcher kit or a builder of requests |

A new exception needs a review. Run `task style -- --update`, give the reason in the pull request, and add the kind
to the table above if it is new.

### Exceptions to the argument order

The rule of [Argument order](../../GUIDELINES.md#argument-order) has these exceptions, apart from the callbacks that
the handler lifecycle fixes:

- `Interceptor.intercept(exchange, next)`: `next` is a callback, and a callback goes last.
- The tests of `KeepWhen.where`, `(trace, request)`: both arguments are data of the request.

### Tests that stay scenarios

[Tests](../../GUIDELINES.md#tests) asks for one behaviour for each test, with no logic. Some tests check a scenario,
and keep one test with a loop or more than one step:

- Concurrency, processes and sockets: the supervisor of the workers, the proxy, the reuse of a connection.
- A walk through the cursors of a list, which runs until no cursor comes back.
- A rate limit that moves the clock between requests.
- A flow that a page of the documentation shows from start to end, for example the upload with a ticket.
- The conventions of an app (`expectConventions`), and the test of the memory of a large stream.

### The STE check

`tool/check_ste.dart` warns about comments that do not obey some rules of ASD-STE100. `task analysis` runs it. See
[The STE check](writing-docs.md#the-ste-check) for its rules.

## The check of copies

`task lint` also runs `dcm check-code-duplication`. It finds a
function, method or test case with the same body in two places. Like the rest of DCM, it needs a license, so it runs
only when you call it: `task check` and CI do not run it.

```sh
task lint                # the rules of DCM, then the copies: fails on a copy that is not in the baseline
task lint -- --update    # writes the baseline of the rules and the baseline of the copies again
```

The license limits the lines that one run of DCM analyses. A larger run gives no list, so the check runs in scopes:

| Scope | Folders | Why |
|---|---|---|
| `packages/*/lib` | The `lib` folders of every package, together | Finds a copy across packages |
| `packages/<name>/test` | The `test` folder of one package | The tests of all the packages together are larger than the limit |
| `examples/*/lib` | The `lib` folders of the examples, together, except `examples/tutorial/step_*` | Finds a copy across examples. The steps of the tutorial are left out: each step repeats the code of the step before it on purpose, so that a reader can open one step alone |

If DCM tells that a scope is larger than the limit, the check fails with that reason. It never reads the message as
"no copies". Make the scope smaller in `tool/check_dcm.dart`.

The baseline `tool/dcm_duplicates_baseline.json` lists each kept copy by its scope, its two files and the name of the
member, with no line numbers. Thus an entry stays correct when other code of the two files changes. A copy that the
baseline does not have fails, and so does an entry with no copy now, until `task lint -- --update` removes it. The
baseline only gets smaller.

If the check finds a copy:

- In `lib`, hoist it as [GUIDELINES.md](../../GUIDELINES.md#shared-code-between-packages) says, to the lowest
  package that the siblings already use. Code that only looks the same can stay apart: keep it in the baseline.
- In a test, remove a test case that is a true copy. A helper that a test repeats on purpose, to keep the test easy
  to read, can stay in the baseline.

## The names across packages

Sibling packages use the same name for the same concept
([GUIDELINES.md](../../GUIDELINES.md#names-that-reveal-intention)). Use the names of these tables in new code.
`<Lib>` is the name of the library, for example `Shelf` or `Relic`.

### Servers and adapters

`cadence_io`, `cadence_shelf`, `cadence_relic`, `cadence_server` and `cadence_dart_frog`.

| Concept | Name | Not |
|---|---|---|
| Start a server, and give a `Checked` of the running server | `start<Lib>`: `startShelf`, `startRelic`; `startWorker` for one worker of `cadence_server` | `runWorker` |
| Start a server, and stop on a signal | `serve<Lib>`: `serveShelf`, `serveRelic`. `cadence_server` keeps `serveCadence` | |
| The running server | `Cadence<Lib>Server`: `CadenceShelfServer`, `CadenceRelicServer`. `ServerWorker` (one worker) and `CadenceHost` (dart_frog owns the server) are other concepts | `ShelfServer` |
| An app as a handler of the library | `to<Lib>`: `toShelf`, `toRelic`. The file routes of dart_frog keep `cadenceApp`, `cadenceFrog` and `cadenceProvider` | `cadenceHandler` |
| A request of the library to a `RawRequest` | `from<Lib>`: `fromShelf`, `fromRelic`, `fromHttpRequest` | |
| A `RawResponse` to a response of the library | `to<Lib>Response`: `toShelfResponse`, `toRelicResponse`. `writeRawResponse` and `writeHttpResponse` write to `dart:io` | |
| A `dart:io` request in, and a response written | `handleHttpRequest` | `answerHttpRequest` |
| The connection view of a request | `connectionViewOf` | `connectionViewOfHttpRequest` |
| The parts of a `ClientIp` | `addressOf(view)`, `uriOf(view)`, `isHttps(view)`, with the view of `connectionViewOf` | `uriFrom`, `httpsOf`, the shelf extension `resolve` |
| The source of a request (`RequestMeta.source`), and the runtime of `buildForRuntime` | `<lib>Source`: `shelfSource`, `relicSource`, `serverSource`, `dartFrogSource` | a string literal |
| The text output and the error output (named options and parameters) | `out`, `err` | `errors` |
| The address of a server (a `Uri`) | `uri`, `adminUri`, `serverUri` | `url`, `adminUrl`, `serverUrl` |
| The lines of issues for an operator | `writeIssues(sink, title, issues)` | |
| Open requests, the stop and the time limits | `openRequests`, `stop({timeout})`, `close()`, `timeouts`, `shutdownTimeout`, `unreadLimit`, `unreadWait` | |
| The `RequestContext` of cadence | `ctx`. The `RequestContext context` of dart_frog is the type of dart_frog: keep it | |
| The entry of a dart_frog host | `CadenceHost.run(handler, ip, port)`: the signature of a custom entry point of dart_frog | |

### Stores

The stores of `cadence`, `cadence_sql`, `cadence_sqlite`, `cadence_aws`, `cadence_auth`, `cadence_uploads` and
`cadence_webhooks`, and the fakes of `cadence_test`.

| Concept | Name | Not |
|---|---|---|
| A store class | `<Prefix><Thing>Store`: `Pg…`, `Sqlite…`, `Dynamo…`, `S3…`, `LocalDisk…`; `InMemory…` for an app, `Fake…` in a test library | |
| Delete the rows that ended | `purge`, with a named time: `now` when a row has its own end (sessions, idempotency keys), `before` for a retention (webhook attempts, operations) | `prune`, `deleteExpired`, a positional time |
| Add a record that must be new | `create`, which gives `Conflict` if the record exists | `add` |
| Keep a record, and replace an earlier one | `save` | `put` |
| Try a job or an effect again later | `retryLater` (outbox) and `requeue` (job): `requeue` also puts back a job that asked for more time | |
| The value and the parameter of a column | the methods `valueOf(item)` and `paramOf(value)` | public function fields `value`, `param` |
| A column of an array | `PgFilterColumn.array`, `SqliteFilterColumn.json`: the name tells the storage | |
| A reason of a `Conflict` | the `const` of the interface that owns it, for example `JobStore.claimLost` | a string literal |

## A checklist for a review

- [ ] Each public function reads as a list of named steps, at one level of detail.
- [ ] Each function does one thing, and its body has 20 lines or fewer, or it is a kept exception with a reason.
- [ ] The decisions are in pure steps; the I/O is in a few steps at the edges.
- [ ] The arguments go from the oldest to the data, with at most three positional ones; the callbacks of
      the handler lifecycle keep the value first.
- [ ] A value with cases is a sealed type, read by an exhaustive `switch`.
- [ ] Fields are `final`, there are no setters, and collections are not shared with a caller.
- [ ] `dynamic`, `as` and `!` stay at a boundary, in a small step.
- [ ] Special cases return early, and there is no `else` after a `return`.
- [ ] A function answers or changes, not both.
- [ ] Names say what a thing means, and sibling packages use the same names.
- [ ] Numbers and strings with a meaning are named constants.
- [ ] Code that siblings must agree on is in one shared place.
- [ ] Comments say why, in STE, and each public API has a doc comment.
- [ ] Each test checks one behaviour, has no logic, and has 20 lines or fewer.
- [ ] `task analysis` passes, and the baseline of the style check did not grow, or the pull request gives the reason.

