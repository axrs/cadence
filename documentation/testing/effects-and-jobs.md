# Testing effects, jobs and webhooks

Check the effects that a handler records, the work after the response, the outbox and its relay, the jobs, and
the deliveries of a webhook provider.

## When to use it

| The test | Use |
|---|---|
| Which effects a request recorded, and their state | `res.effects` with `isRecordedEffect` and `hasNoEffects` |
| The state between the response and the work after it | `AfterResponseMode.deferred` and `app.settle()` |
| An effect that failed, and the relay that delivers it later | `FakeOutboxStore` and `app.jobs.relay()` |
| A job, its retries and its schedule | `MkJobs`, `isJob`, `JobProbe` and `expectJobContracts` |
| A webhook endpoint | `MkWebhook` and `expectWebhookConvention` |

A handler records effects. It does not call other systems. Thus a test of a handler checks the records, and a test of
the delivery checks the system that got them.

## Setup

This app adds a note and records `NoteAdded`. The event goes through the outbox, and the engine also tries it at
once after the response:

<!-- sample: ../samples/lib/testing/effects.dart#app -->
```dart
/// The event that a new note was added.
final class NoteAdded {
  /// Makes the event for the note with the [text].
  const NoteAdded(this.text);

  /// The text of the note.
  final String text;

  /// The contract of the event. The outbox keeps the event as this Data.
  static const contract = Contract<NoteAdded>(name: 'NoteAdded', schema: ObjectRule(_read), toData: _toData);

  static Checked<NoteAdded> _read(ObjectReader f) {
    final text = f.required('text', const TextRule());
    return f.build(() => NoteAdded(text.value));
  }

  static Object? _toData(NoteAdded event) => {'text': event.text};
}

/// A system that the app tells about each new note.
abstract interface class Inbox {
  /// Tells the system about the [text]. Gives a `Fail` if the system does not answer.
  Future<Checked<void>> notify(String text);
}

/// The dependencies: the notes in memory, and the inbox.
typedef InboxDeps = ({List<String> notes, Inbox inbox});

/// The event goes through the outbox. The engine also tries it at once after the response.
final inboxEffects = EffectRegistry<InboxDeps>([
  EffectRoute.outbox<NoteAdded, InboxDeps>(
    NoteAdded.contract,
    eager: true,
    handle: (event, ctx, deps) => deps.inbox.notify(event.text),
  ),
]);

Checked<Note> _readNote(RequestReader r) {
  final body = r.body(Note.contract.schema);
  return r.build(() => body.value);
}

/// `POST /notes`: adds a note, and records the event.
const postNote = Endpoint<Note>.post(
  '/notes',
  name: 'PostNote',
  incoming: RequestContract(name: 'IncomingPostNote', read: _readNote, body: .required),
  authentication: .none,
  idempotency: Idempotency.notApplicable(reason: 'the sample has no key store'),
  responses: {204: ResponseSpec.empty()},
);

/// Adds the note, and records `NoteAdded`. The handler does not call the inbox.
final class PostNoteHandler extends ActionHandler<Note> {
  /// Makes the handler.
  const PostNoteHandler(this.deps);

  /// The dependencies of the request.
  final InboxDeps deps;

  @override
  Future<Reply> handle(Note incoming, RequestContext ctx) async {
    deps.notes.add(incoming.text);
    ctx.effects.record(NoteAdded(incoming.text));
    return const Reply.noContent();
  }
}

/// The routes of the sample.
const inboxRoutes = <Route<Object?, InboxDeps>>[Route<Note, InboxDeps>.of(postNote, PostNoteHandler.new)];
```

`MkApp(effects: EffectHandling(registry: …))` with an outbox route gets a `FakeOutboxStore` and a `FakeUnitOfWork` if
you do not give them. The store removes the records of a work that does not commit, as a real rollback does, so a
test with `failNextCommit` sees no record. Give the store yourself to read it in the test:

<!-- sample: ../samples/test/testing_effects_test.dart#effects -->
```dart
MkApp<InboxDeps> appOf({AfterResponseMode afterResponse = .beforeSendReturns}) => MkApp(
  routes: inboxRoutes,
  deps: (notes: <String>[], inbox: inbox),
  effects: EffectHandling(registry: inboxEffects, outbox: (_) => outbox),
  afterResponse: afterResponse,
);

setUp(() {
  inbox = FakeInbox();
  outbox = FakeOutboxStore();
});

test('the handler records the event, and the engine delivers it after the response', () async {
  final res = await appOf().send(MkRequest.post('/notes', data: {'text': 'Buy milk'}));
  expect(
    res.effects,
    orderedEquals([
      isRecordedEffect<NoteAdded>(
        delivery: EffectDelivery.outbox,
        eager: true,
        status: EffectStatus.delivered,
      ).having((event) => event.text, 'text', 'Buy milk'),
    ]),
  );
  expect(inbox.texts, ['Buy milk']);
});

test('in deferred mode, the client gets the response before the inbox gets the event', () async {
  final app = appOf(afterResponse: .deferred);
  await app.send(MkRequest.post('/notes', data: {'text': 'Buy milk'}));
  expect(app.pending, 1);
  expect(inbox.texts, isEmpty);
  await app.settle();
  expect(inbox.texts, ['Buy milk']);
});

test('if the inbox is down, the event stays in the outbox, and the relay delivers it later', () async {
  final app = appOf();
  inbox.down = true;
  final res = await app.send(MkRequest.post('/notes', data: {'text': 'Buy milk'}));
  expect(res.effects, orderedEquals([isRecordedEffect<NoteAdded>(status: EffectStatus.failed)]));
  expect(outbox.pending, hasLength(1));

  inbox.down = false;
  expect(await app.jobs.relay(), 1);
  expect(outbox.withStatus(.delivered), hasLength(1));
  expect(inbox.texts, ['Buy milk']);
});
```

## Effects

| Helper | What it does |
|---|---|
| `res.effects` | The effects that the handler recorded, with the delivery and the state of each |
| `isRecordedEffect<E>(delivery:, eager:, status:)` | Matches one effect. Add `.having` to check a field of the effect |
| `hasNoEffects` | Matches a response whose handler recorded no effect |
| `AfterResponseMode.deferred` | `send` returns before the work after the response. `app.pending` counts the work, and `app.settle()` runs it |
| `app.sent` | Each `Handled` result, in the sequence of the requests |

| `EffectStatus` | Meaning |
|---|---|
| `discarded` | The request did not commit, so the effect does not go out |
| `stored` | The effect is in the outbox. The relay delivers it |
| `pending` | The effect waits for the work after the response |
| `delivered` | The work after the response delivered it |
| `failed` | The delivery failed. An outbox effect stays for the relay. An `afterCommit` effect is dropped |

## The outbox

`FakeOutboxStore` keeps each entry in memory. `records`, `pending` and `withStatus(FakeOutboxStatus.delivered)`
give the entries, and `log` gives each call to the store. `failNext(issues)` makes the next call fail, to test the
relay when the database fails.

`app.jobs.relay()` delivers the entries that are due and gives their number. `app.relay()` gives an
`OutboxRelay` with your own options.

## Jobs

`MkApp(jobs: Jobs(registry: …))` gets a `FakeJobStore` and a `FakeOutboxStore`. The
[guide to jobs](../guides/jobs.md#tests) has a complete test.

| Helper | What it does |
|---|---|
| `app.jobs.queued` | The jobs that wait, as `QueuedJob` values |
| `isJob(job).having(…)` | Matches a queued job, and parses its input with the contract of the job |
| `app.jobs.enqueue(job, input)` | Puts a job in the queue, as a request does |
| `app.jobs.runQueued()` | Delivers the outbox, then runs one attempt of each due job |
| `app.jobs.runUntilSettled()` | Runs again until no job is open, and moves the clock through each backoff |
| `app.jobs.runDue()` | Runs the scheduler, then `runQueued` |
| `MkJobReport` | `attempts`, `ran(job)` and `withNext(JobNext.dead)`. `allJobsDone` matches a report with no failure |
| `JobProbe(handler).run(input, attempt:)` | Runs one job handler with no app |
| `expectJobContracts(app)` | Checks that each job contract gives its input back |
| `FakeJobStore`, `FakeJob` | The store and its entries, for a test that reads the store |

## Webhooks

`MkWebhook.stripe(secret:, clock:)` from `package:cadence_test/webhooks.dart` signs a delivery as Stripe does.
`withNewId` and `withUnknownType` change an event. `expectWebhookConvention` sends ten deliveries and checks each
rule of the convention. The [guide to webhooks](../guides/webhooks.md#tests) has a complete test.

## Limits

- `MkApp` runs no workers. A test runs the jobs and the relay with `app.jobs`.
- `FakeOutboxStore` and `FakeJobStore` are not shared between two `MkApp` values, unless you give the same store to
  each.
