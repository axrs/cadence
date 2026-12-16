# Testing handlers with MkApp

Send requests through the whole engine in memory, with mocks for the dependencies of the app, and check the
status, the data, the issues, the trace and the logs of each response.

## When to use it

| The test | Use |
|---|---|
| A route, as a client sees it: the status, the headers, the body | `MkApp` and `MkRequest` |
| One handler, with no route and no request | `HandlerProbe` |
| A dependency that answers as the test tells it | A recording mock with `MkQueue` |

`MkApp` builds the app with `App.build`, and each request goes through each node of the engine. There is no
port and no transport, so a test takes milliseconds.

## Setup

Add `cadence_test` to `dev_dependencies`. This app saves notes in a store, and makes an id for each new note:

<!-- sample: ../samples/lib/testing/handlers.dart#app -->
```dart
/// A store of notes. Each method gives a `Fail` if the database fails.
abstract interface class NoteRepo {
  /// Gives the note with the [id], or `null`.
  Future<Checked<Note?>> find(String id);

  /// Saves the [note] with the [id].
  Future<Checked<void>> save(String id, Note note);
}

/// The dependencies: the store, and the generator of new ids.
typedef NoteRepoDeps = ({NoteRepo notes, IdGenerator ids});

Checked<Note> _readNewNote(RequestReader r) {
  final body = r.body(Note.contract.schema);
  return r.build(() => body.value);
}

/// `POST /notes`: adds a note for the caller.
const addNote = Endpoint<Note>.post(
  '/notes',
  name: 'AddNote',
  incoming: RequestContract(name: 'IncomingAddNote', read: _readNewNote, body: .required),
  authentication: .required,
  idempotency: Idempotency.notApplicable(reason: 'the sample has no key store'),
  responses: {201: ResponseSpec.of(Note.contract)},
  issues: {Unavailable.info},
);

/// Saves the note with a new id, and writes a log line.
final class AddNoteHandler extends ActionHandler<Note> {
  /// Makes the handler.
  const AddNoteHandler(this.deps);

  /// The dependencies of the request.
  final NoteRepoDeps deps;

  @override
  Future<Reply> handle(Note incoming, RequestContext ctx) async {
    final id = deps.ids.next();
    final saved = await deps.notes.save(id, incoming);
    return Reply.from(saved, (_) {
      ctx.logger.info('note.added', fields: {'noteId': id});
      return Reply.created(Note.contract.of(incoming), location: Uri.parse('/notes/$id'));
    });
  }
}

/// Gives the note, or `404`.
final class FindNoteHandler extends ActionHandler<String> {
  /// Makes the handler.
  const FindNoteHandler(this.notes);

  /// The store.
  final NoteRepo notes;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => Reply.from(
    await notes.find(incoming),
    (note) => note == null ? Reply.fail(NotFound('note', id: incoming)) : Reply.ok(Note.contract.of(note)),
  );
}

/// The routes of the sample.
final noteRepoRoutes = <Route<Object?, NoteRepoDeps>>[
  Route<String, NoteRepoDeps>.of(getNote, (deps) => FindNoteHandler(deps.notes)),
  const Route<Note, NoteRepoDeps>.of(addNote, AddNoteHandler.new),
];
```

A recording mock replaces the store. It gives each call to an `MkQueue`, which gives the first answer that agrees
with the call and records the call:

<!-- sample: ../samples/test/testing_handlers_test.dart#mock -->
```dart
/// The calls to a `NoteRepo`.
sealed class NoteRepoCall {}

final class FindNote extends NoteRepoCall {
  FindNote(this.id);
  final String id;
}

final class SaveNote extends NoteRepoCall {
  SaveNote(this.id, this.note);
  final String id;
  final Note note;
}

/// A recording mock: one queue for each answer type.
final class MkNoteRepo implements NoteRepo {
  final mkFind = MkQueue<NoteRepoCall, Checked<Note?>>(name: 'find');
  final mkSave = MkQueue<NoteRepoCall, Checked<void>>(name: 'save');

  @override
  Future<Checked<Note?>> find(String id) => mkFind.reply(FindNote(id));

  @override
  Future<Checked<void>> save(String id, Note note) => mkSave.reply(SaveNote(id, note));
}
```

`@Mk([NoteRepo])` and `cadence_test_gen` write these classes for you. Build the app for each test:

<!-- sample: ../samples/test/testing_handlers_test.dart#setup -->
```dart
late MkNoteRepo notes;
late MkApp<NoteRepoDeps> app;

setUp(() {
  notes = MkNoteRepo();
  app = MkApp(
    routes: noteRepoRoutes,
    deps: (notes: notes, ids: MkIds(['nte_1', 'nte_2'])),
    authenticator: MkAuthenticator.as('usr_ana'),
    work: const UnitOfWork.none(reason: 'the store is a mock'),
  );
});
```

## Requests and matchers

<!-- sample: ../samples/test/testing_handlers_test.dart#requests -->
```dart
test('a note that exists gives 200 with the contract of a note', () async {
  notes.mkFind.next(MkReply.pass(const Note('Buy milk')), condition: isA<FindNote>());
  final res = await app.send(MkRequest.get('/notes/nte_1'));
  expect(res, hasStatus(200));
  expect(res, hasContract(Note.contract, isA<Note>().having((note) => note.text, 'text', 'Buy milk')));
  expect(res.trace, visited([.routeMatched, .handle]));
});

test('a missing note gives 404 with an issue', () async {
  notes.mkFind.next(MkReply.pass(null));
  final res = await app.send(MkRequest.get('/notes/nte_9'));
  expect(res, hasProblem(status: 404, issues: [hasIssue(code: 'cadence.not_found')]));
});

test('a new note gets the next id, a Location header and a log line', () async {
  notes.mkSave.next(MkReply.pass(null));
  final res = await app.send(MkRequest.post('/notes', data: {'text': 'Call Bo'}));
  expect(res, allOf(hasStatus(201), hasHeader('location', ['/notes/nte_1'])));
  expect(notes.mkSave.take(), isPass(isA<SaveNote>().having((call) => call.id, 'id', 'nte_1')));
  expect(app.logs, contains(hasLog(message: 'note.added', fields: {'noteId': 'nte_1'})));
});

test('a failure of the store gives 503', () async {
  notes.mkSave.next(MkReply.fail(const Unavailable()));
  final res = await app.send(MkRequest.post('/notes', data: {'text': 'Call Bo'}));
  expect(res, hasStatus(503));
  expect(notes.mkSave.verifyAllUsed(), isPass());
});

test('a body with a wrong field gives 422 at the pointer of the field', () async {
  final res = await app.send(MkRequest.post('/notes', data: {'text': 42}));
  expect(res, hasOnlyIssues([hasIssue(pointer: '/body/text')]));
  expect(res.trace, haltedAt(.fromContent));
});
```

| Helper | What it does |
|---|---|
| `MkRequest.get`, `.post(path, data:)`, `.multipart(method, path, parts)` | Makes a request. `data` is encoded as JSON |
| `.header`, `.query`, `.accept`, `.contentType`, `.bearer`, `.idempotencyKey`, `.ifMatch`, `.version`, `.from(ip)`, `.raw(bytes)` | Changes one part of a request |
| `hasStatus`, `hasHeader`, `hasData`, `hasContract` | Check the response. `hasHeader` and `res.allHeaders` include the headers of the body, as a client gets them; `res.headers` does not |
| `hasProblem(status:, issues:)`, `hasIssue(code:, pointer:, …)`, `hasOnlyIssues` | Check the problem document and its issues |
| `res.data`, `res.text`, `res.bytes` | The body: the decoded Data, the UTF-8 text, and the bytes. `'$res'` shows the start of a problem body |
| `isPass`, `isFail` | Check a `Checked` value |
| `expectPass(checked)` | Gives the value of a `Pass`, for example of `startShelf` or `App.build`. A `Fail` fails the test with each issue |
| `visited`, `haltedAt`, `hasNote` | Check the nodes of the decision trace in `res.trace` |
| `hasLog(level:, message:, fields:)` | Check a line in `app.logs` |
| `MkFile.png`, `.jpeg`, `.pdf`, `.text`, `.disguised` | Makes a file for a multipart request |

### Sample requests and responses

<!-- sample: ../samples/test/testing_handlers_test.dart#samples -->
```dart
test('a sample request from the rules of the endpoint gives 201', () async {
  notes.mkSave.next(MkReply.pass(null));
  final request = MkRequest.sample(addNote, seed: 3).valueOrNull!;
  expect(await app.send(request), hasStatus(201));
});

test('a sample note is a value of the contract of the response', () {
  expect(sampleOutgoing(addNote, status: 201, seed: 3), isPass(isA<Note>()));
});
```

`MkRequest.sample(endpoint, seed:)` makes a request from the rules of the incoming contract: the path parameters,
the query, the headers, the cookies and the body. The request passes the contract, so the test reaches the handler.
`sampleOutgoing(endpoint, status:, seed:)` gives a value of the contract of a response, for example the result of a
fake. The same seed gives the same sample. Both give a `Fail` with `NoSample` and the path of a rule that the
sampler cannot sample, for example a `pattern` with no examples.

## Mocks

| `MkReply` | The answer |
|---|---|
| `MkReply.pass(value)`, `MkReply.fail(kind)` | A `Pass` or a `Fail` |
| `MkReply.value(value)` | A fixed value |
| `MkReply.later(delay, value)` | A value after a delay, to test a deadline |
| `MkReply.compute((call) => …)` | A value from the call |
| `MkReply.throws(error)` | An exception. Use it only to test the safety net |

`next(reply, condition:, count:)` adds an answer. `take()` and `takeAll()` give the recorded calls, and
`verifyAllUsed()` fails if an answer was not used. If no answer agrees with a call, the default is a `Fail` with
`Unexpected`, as a server gives a 500.

`MkAuthenticator.as(user, scopes:)` makes each caller authenticated, `.anonymous()` makes no caller, and
`.refusing()` gives 401. `MkClock` changes its time only when the test calls `advance`, and `MkIds` gives the ids
of the test in their sequence. Put an `IdGenerator` in the dependencies to use it.

## One handler

`HandlerProbe` runs one handler with no app of yours. `run` calls the handler with a value, and `send` sends a
request through an app with one route:

<!-- sample: ../samples/test/testing_handlers_test.dart#probe -->
```dart
test('a probe runs one handler with no routes, and with no request', () async {
  final probe = HandlerProbe(getNote, FindNoteHandler(notes));
  notes.mkFind.next(MkReply.pass(const Note('Pay rent')));
  final reply = await probe.run('nte_2');
  expect(reply, isA<Respond>().having((respond) => respond.status, 'status', 200));
  expect(notes.mkFind.take(), isPass(isA<FindNote>().having((call) => call.id, 'id', 'nte_2')));
});
```

## Options

| `MkApp` option | Default | What it does |
|---|---|---|
| `strict` | `true` | Fails the test for an internal issue, or for a status or an issue that the endpoint does not document |
| `authenticator` | None | The authenticator of the app |
| `work` | `FakeUnitOfWork` if the app needs one | The unit of work |
| `clock` | An `MkClock` at 2026-01-01 | The clock of the app, the jobs and the limits |
| `afterResponse` | `beforeSendReturns` | When the effects after the response run. See [testing effects and jobs](effects-and-jobs.md) |
| `rateLimits` | None | `MkRateLimits`. See [rate limits](../guides/rate-limits.md) |

Each other option has the same meaning as in `App.build`.

To test the app that your service runs, give it to `MkApp.of`:

```dart
final app = MkApp.of(expectPass(buildMyNotesApp(MyNotesDeps.fake(notes: store))));
```

The test app keeps these settings of the app: the routes, the versions, the authenticator, the codecs, the unit of
work and its options (`workDefaults`, `commitWhen`), the policy of the idempotency keys, the effect routes, the
options of the outbox relay, the jobs, the paging, the security, the languages, the interceptors, the rules of the
rate limits, the feature flags, the operation store, the sockets and the namespace. Thus such a setting that you add
to the builder is also in the tests.

`MkApp.of` replaces these settings with the parts of a test:

| Setting of the app | In the test app |
|---|---|
| `observability` | The log lines go to `app.logs`. The metrics, the spans and the traces do not go out |
| `clock` | An `MkClock` at 2026-01-01, or the `clock` that you give |
| The store of the rate limits | An `MkRateLimits` with the rules of the app, or the `rateLimits` that you give |
| The idempotency store, the outbox store and the job store | A fake store for each store that the routes need, or the store that you give |
| `outgoing` | `fail` in strict mode |

Give `work` to replace the unit of work, for example with a `FakeUnitOfWork`. Give `sockets` to replace the sockets.
An app with a socket endpoint builds with its sockets, and `app.send` serves its HTTP routes. To open a socket, use
`MkSocket`.

If the root `R` of the app is not its dependencies `D`, give `MkApp.of` an `unbound` function that makes a `D` from
the root. The default is the `unbound` function of the app. The test app calls it one time, and uses the result as
`app.deps`: a route with no work, the effects and the jobs get it. The unit of work and the interceptors get
the root of the app. If an interceptor gives a different root with `withRoot`, only the unit of work gets that root.

## Issues and statuses

In strict mode, a response with a status or an issue that the endpoint does not declare fails the test. The
message gives the line to add to the endpoint. A strict test thus keeps the documents of the API correct.

If a handler or a store throws, the safety net gives a `500`, and strict mode fails the test. The message gives the
type, the message and the first five frames of the stack of the exception, from the error line of the request in
`app.logs`. Thus you see the line that threw without `strict: false`.

## Limits

- `MkApp` does not open a port. To test an adapter, use `runAdapterConformance`.
- `MkRequest.version` with no source uses the first source of the version policy.
