# Units of work, transactions and effects

How cadence keeps the data of a request and its side effects together: one transaction for each request, a
settle step that commits or rolls back, effects that go out only after a commit, and the work after the response.

## The idea

- A **unit of work** begins one **work** for each request, before the handler runs, and the engine settles it
  after the response is decided. With a database, a work is a transaction.
- The work makes the dependencies `D` of the request. Their stores use the transaction of the work, so everything
  that a handler writes commits or rolls back together.
- An **effect** is something that the handler wants to happen outside the request: an event, an email, a call to
  another system. The handler does not do it. It records it with `ctx.effects.record`, and the engine delivers it
  only if the work commits.
- The **settle step** decides: commit, or roll back. The default commits a response below 400.
- The **work after the response** is what the engine does after the adapter sends the response, for example the
  delivery of an effect.

The handlers do not begin, commit or roll back. So a handler cannot forget to roll back after a failure, and the
outbox and the idempotency record are always in the same transaction as the data.

## A unit of work

`TransactionUnitOfWork` takes the functions of the app: begin, bind, commit and roll back. cadence knows nothing
about the database. This sample keeps a copy of the rows for each request:

<!-- sample: lib/concepts/work.dart#work -->
```dart
/// The committed texts of the notes, and the messages that the effects sent. A real app has a database here.
final class NotesDb {
  /// The committed text of each note, by id.
  final Map<String, String> texts = {};

  /// The messages that the effect handler sent.
  final List<String> sent = [];
}

/// The dependencies of one request: a copy of the texts that only this request changes.
final class NoteTx {
  /// Begins a transaction on the [db].
  NoteTx(this.db) : texts = Map.of(db.texts);

  /// The database.
  final NotesDb db;

  /// The texts as this transaction sees them.
  final Map<String, String> texts;
}

/// The unit of work: one transaction for each request, which the engine commits or rolls back.
///
/// The effect handlers run after the work closes, so they get the dependencies of `unbound`: a view of the
/// committed texts.
final notesWork = TransactionUnitOfWork<NotesDb, NoteTx, NoteTx>(
  begin: (db, options) async => Pass(NoteTx(db)),
  bind: (db, tx, work) => tx,
  commit: (tx) async {
    tx.db.texts
      ..clear()
      ..addAll(tx.texts);
    return Checked.ok;
  },
  rollback: (tx) async => Checked.ok,
  unbound: NoteTx.new,
);
```

| Unit of work | Package | Use |
|---|---|---|
| `TransactionUnitOfWork` | `cadence` | A store with a transaction object, from functions of the app |
| `PgUnitOfWork` | `cadence_sql` | A Postgres transaction for each request |
| `SqliteUnitOfWork` | `cadence_sqlite` | A SQLite transaction for each request, with one write queue. See [SQLite](../runtimes/sqlite.md) |
| `BatchedUnitOfWork` | `cadence_aws` | One DynamoDB batch for each request |
| `NoUnitOfWork` (`UnitOfWork.none`) | `cadence` | No transaction; give the reason |
| `FakeUnitOfWork` | `cadence_test` | A test that examines the log of the work |

The `unbound` function makes `D` with no transaction. The engine uses it for a route with no work, for the effect
handlers and for the jobs. `App.build` refuses an app that needs it and does not have it, with an issue at
`/settings/unbound`.

Give `App.build` the root type of the work. If the root has a wider static type, for example `Object?` from the
configuration, and the work takes a `String`, `App.build` gives the issue `workRoot` at `/settings/work`. Write
`App.build<String, Deps>(...)`.

## Options of the work

| Option | Values | Default |
|---|---|---|
| `scope` | `request`, `none` (the route opens its own transactions, for example a long export), `attempt` (jobs only) | `request` |
| `isolation` | `readCommitted`, `repeatableRead`, `serializable` | The default of the database |
| `readOnly` | `true` or `false` | `true` for `GET`, `HEAD` and `QUERY` |
| `timeout` | A `Duration` | None |

Give the options of the app with `App.build(workDefaults:)`, and the options of one route with `Route.of(work:)`.

If a commit finds a concurrent update, the unit of work gives `Conflict(reason: 'concurrent_update')`. The engine
then runs the request again, up to the attempts of its `RetryPolicy` (3 by default). A handler that records effects
records them again in the new attempt, and the effects of the failed attempt are dropped.

## Effects

An effect is a value of the app. The registry tells the engine how to deliver each type:

<!-- sample: lib/concepts/work.dart#effect -->
```dart
/// The event of a changed note. The handler records it, and the engine delivers it after the commit.
final class NoteChanged {
  /// Makes the event for the note [noteId].
  const NoteChanged(this.noteId);

  /// The id of the note.
  final String noteId;
}

/// The effects of the app: a `NoteChanged` goes to the other users after the commit.
final notesEffects = EffectRegistry<NoteTx>([
  EffectRoute.afterCommit<NoteChanged, NoteTx>(
    handle: (event, ctx, tx) async {
      tx.db.sent.add('note ${event.noteId} changed');
      return Checked.ok;
    },
  ),
]);
```

| Delivery | When | Guarantee | Use |
|---|---|---|---|
| `EffectRoute.afterCommit` | After the response, in the same process | At most one time; the engine can drop it. A failure of the handler, in a request or a job, writes an `error` log record | A purge of a cache, a notice that costs nothing if lost |
| `EffectRoute.outbox` | The engine adds it to the outbox in the transaction; a relay delivers it | At least one time | A domain event, an email, a call to another system |
| `EffectRoute.outbox(eager: true)` | After the response, and the relay delivers it if that fails | At least one time, with less delay | An event that a client waits for |
| `EffectRoute.analytics` | `afterCommit` or `outbox` | As its delivery | An analytics event, with its personal fields removed |

An outbox effect has a contract, so a relay in another process can read it. The relay claims each entry, delivers
it, and tries it again with a backoff after a failure. An entry that fails too many times becomes a dead letter.
Because delivery is at least one time, an outbox handler must be safe to repeat: use `ctx.effectId` as the
idempotency key at the other system. An `orderingKey` delivers the effects of one key in sequence.

If the app has jobs, `App.build` adds a job that runs the relay. Else, run `OutboxRelay.runOnce` or
`OutboxRelay.runForever` in your own process.

A request or a job attempt can record 1,000 effects at most. Change the limit with `EffectHandling(maxEffects:)`;
`JobRunner.of` uses the same value. A request with more effects gets a `500`, and its work rolls back. Its trace
shows `cadence.too_large` at `/effects`. A job attempt with more effects fails with the same issue. To do more work,
enqueue it in more jobs.

## The settle step

<!-- sample: lib/concepts/work.dart#handler -->
```dart
/// `PUT /notes/:noteId` for an action. An action has no current version to compare with `If-Match`, so the
/// endpoint has no preconditions.
const writeNote = Endpoint<IncomingPutNote>.put(
  '/notes/:noteId',
  name: 'WriteNote',
  incoming: IncomingPutNote.contract,
  preconditions: .none,
  responses: {204: ResponseSpec.empty()},
  issues: {Conflict.info},
  authentication: .none,
  description: 'Writes the text of a note.',
);

/// Writes the text of a note, and records `NoteChanged`. If all the notes have more than 250 characters, the
/// handler refuses the request after the write. The engine then rolls back the write and drops the event.
final class WriteNoteHandler extends ActionHandler<IncomingPutNote> {
  /// Makes the handler on the transaction [tx].
  const WriteNoteHandler(this.tx);

  /// The transaction of the request.
  final NoteTx tx;

  @override
  Future<Reply> handle(IncomingPutNote incoming, RequestContext ctx) async {
    tx.texts[incoming.noteId] = incoming.body.text;
    ctx.effects.record(NoteChanged(incoming.noteId));
    final total = tx.texts.values.fold(0, (sum, text) => sum + text.length);
    if (total > 250) return Reply.fail(const Conflict(reason: 'quota_exceeded'));
    return const Reply.noContent();
  }
}

/// Builds the app. A response below `400` commits; the default of `commitWhen` is `Commit.statusBelow(400)`.
Checked<App<NotesDb, NoteTx>> buildNotesWorkApp(NotesDb db) => App.build<NotesDb, NoteTx>(
  routes: const [Route.of(writeNote, WriteNoteHandler.new)],
  root: db,
  work: notesWork,
  effects: EffectHandling(registry: notesEffects),
  commitWhen: Commit.statusBelow(400),
);
```

| Request | Status | The write | The event |
|---|---|---|---|
| A note that keeps the total at 250 characters or fewer | 204 | Committed | Sent after the response |
| A note that takes the total over 250 characters | 409 | Rolled back | Dropped |

The handler wrote before it refused, and the engine still kept nothing. `commitWhen` can change the rule for the
app, or for one route with `Route.of(commitWhen:)`: `Commit.always()` commits a 4xx too, for example to keep a
record of a refused attempt. If the commit fails, the response becomes a `500`, and no effect goes out.

A store that keeps a change outside the transaction can undo it with `Work.onRollback`. If the work rolls back, or
its commit fails, the engine runs each action, the last action first. `Uploads.claim` uses it to release the claim.

## The work after the response

`App.handle` gives a `Handled` with the response and `afterResponse`: the work to do after the response, such as
the delivery of `afterCommit` and eager effects. Each adapter sends the response first, then calls `afterResponse`.
On AWS Lambda, the adapter calls it before the next invocation, because the runtime can freeze the process after
the response. A test calls it itself, as the test of this sample does.

## How it fits

- [The architecture](architecture.md): the root `R` and the dependencies `D`.
- [The request flow](request-flow.md): where the work begins, and the settle step.
- [Endpoints, routes and handlers](handlers.md): the route factory that gets `D`.

## Where to use it

- The [tutorial](../tutorial/README.md) moves a service to Postgres with one transaction for each request.
- The [guides](../guides/README.md) cover idempotency keys and background jobs, which use the same work.
- The [operations](../operations/README.md) section covers the relay and the dead letters in production.
- The guide to [domain events](../guides/domain-events.md) sends the same event to more than one handler.
