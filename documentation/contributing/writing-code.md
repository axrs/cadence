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

A public function is the outline. Each step is a private function whose name is a verb, and the value from the step
before is its last argument:

<!-- sample: lib/contributing/code_style.dart#steps -->
```dart
/// Reads an order line from the decoded [json] of a request. The product must be in the [catalogue].
///
/// Gives a `Fail` with the issue of the first step that fails. This function does not throw.
Checked<OrderLine> readOrderLine(Set<String> catalogue, Object? json) =>
    _toLine(json).andThen((line) => _checkSku(catalogue, line)).andThen(_checkQuantity);
```

A step that reads untyped data uses a pattern, not `as`, `dynamic` or `!`:

<!-- sample: lib/contributing/code_style.dart#pattern -->
```dart
Checked<OrderLine> _toLine(Object? json) => switch (json) {
  {'sku': final String sku, 'quantity': final int quantity} => Pass(OrderLine(sku, quantity)),
  _ => Fail(Issues.single(const Required(), at: IssuePath.body)),
};
```

A check returns early for each special case, and the main path comes last, with no `else`:

<!-- sample: lib/contributing/code_style.dart#guard -->
```dart
Checked<OrderLine> _checkQuantity(OrderLine line) {
  if (line.quantity < 1) return _badQuantity(const TooSmall(Bound(measure: .value, limit: 1)));
  if (line.quantity > maxQuantity) return _badQuantity(const TooLarge(Bound(measure: .value, limit: maxQuantity)));
  return Pass(line);
}
```

## Types and values

A sealed type gives each case only its own data, and an exhaustive `switch` reads it:

<!-- sample: lib/contributing/code_style.dart#sealed -->
```dart
/// The stock of a product. Each case has only its own data.
sealed class Stock {
  /// Makes the stock.
  const Stock();
}

/// The product is in stock.
final class InStock extends Stock {
  /// Makes the stock of [count] items.
  const InStock(this.count);

  /// The number of items in stock. It is more than 0.
  final int count;
}

/// The product is sold out.
final class SoldOut extends Stock {
  /// Makes the stock of a product that is sold out.
  const SoldOut();
}

/// Gives a text for the [stock]. The `switch` has a case for each type of [Stock].
String describeStock(Stock stock) => switch (stock) {
  InStock(:final count) => '$count in stock',
  SoldOut() => 'sold out',
};
```

A collection literal builds a value at once, instead of a variable that `add` calls fill:

<!-- sample: lib/contributing/code_style.dart#expression -->
```dart
/// Gives the headers of the response for the [line]. The header `etag` is there only if the [etag] is not `null`.
Map<String, String> lineHeaders(OrderLine line, {String? etag}) => {
  'content-type': 'application/json',
  'x-quantity': '${line.quantity}',
  'etag': ?etag,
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

Some code is clearer as it is: a codec that reads untyped JSON, CBOR or XML; an exhaustive `switch` with one short
line for each case; a table of constants; a builder that lists the fields of a large record. There is no `ignore`
comment for the style check. An exception stays as an entry of the baseline, and its reason is written down:

- A warning needs nothing. `dynamic` in a codec, or a `!` right after a `containsKey`, only adds to a count.
- A finding that fails stays in the baseline.
- A new exception needs a review. Run `task style -- --update`, give the reason in the pull request, and add the
  entry and its reason to the list of kept cases in the audit.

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

