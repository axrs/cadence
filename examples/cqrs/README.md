# Example: CQRS to-do list

An example service that uses cadence to split commands from queries (command and query responsibility segregation, CQRS). It is a to-do list, small on purpose, and it runs on shelf with a database in memory.

The write side and the read side keep different models of a task. A command changes the write model and records an event. The event goes through the outbox, and a projector applies it to the read model. Queries read only the read model.

| Endpoint | Request | Side | Shows |
|---|---|---|---|
| `CreateTask` | `POST /tasks` | write | `202` with `Location` and the version, and the event `TaskChanged` through the outbox |
| `UpdateTask` | `PUT /tasks/:taskId` | write | A required `If-Match` (`428`, `412`), and a rule of the write model (`409`) |
| `DeleteTask` | `DELETE /tasks/:taskId` | write | `202`, and a deleted task in the read model |
| `GetTask` | `GET /tasks/:taskId` | read | `ETag` and `304`, and `minVersion` for read-your-writes (`503` with `Retry-After`) |
| `ListTasks` | `GET /tasks` | read | Signed cursors, sorted by title |

- [Setup](#setup)
- [Run it locally](#run-it-locally)
- [Explore requests with cadence dev](#explore-requests-with-cadence-dev)
- [Walkthrough](#walkthrough)
- [How the projection works](#how-the-projection-works)
- [Read your own writes](#read-your-own-writes)
- [When CQRS is not worth it](#when-cqrs-is-not-worth-it)
- [How the code is laid out](#how-the-code-is-laid-out)
- [Tests](#tests)

## Setup

You need the **Dart SDK 3.10.7 or later** and **curl**. Nothing else: the database is in memory.

The repository is a [pub workspace](https://dart.dev/tools/pub/workspaces). Run `dart pub get` once, at the root of your clone:

```sh
cd cadence   # the root of the repository
dart pub get
```

## Run it locally

```sh
cd examples/cqrs/cqrs_service
dart run bin/server.dart
```

The server listens on `http://localhost:8080`. Set `PORT` to use another port. It writes its log as text, one line for each event, so you can watch the projection follow each command. It also runs the outbox relay, which delivers each event that the server did not deliver right after the response. Press Ctrl+C to stop it.

## Explore requests with cadence dev

`cadence dev` serves the app with the dev root, reloads it when a Dart file changes, and serves the trace explorer:

```sh
cd examples/cqrs/cqrs_service
dart run cadence_cli:cadence dev
```

The output ends with the two addresses:

```text
Listening on http://localhost:8080
Explorer: http://localhost:8080/_cadence
```

Open the explorer in a browser. It shows the requests that the dev server handled since it started, the newest first. Click a request to see its trace: why it got its status, the path through the decision diagram, the issues, the unit of work and a timeline. The bar at the top has the other views:

| View | Shows |
|---|---|
| Requests | The last requests: time, endpoint, status, duration and the node that decided the status |
| Routes | Each route with its authentication, scopes and idempotency, as `cadence routes` shows them |
| Contracts | The contract of each endpoint, expanded |
| Jobs | The jobs of the app and the runs that the workers handled, with a "Run now" button for each scheduled job |
| Outbox | The outbox entries that the relay handled |
| Explain | A form for a dry run (below) |

The app has no jobs: in `cadence dev`, the engine delivers each `TaskChanged` after the response, and no relay runs. Use `dart run bin/server.dart` to see the relay. The data is in memory, so it is lost when `cadence dev` starts again.

For each response with a status of 400 or more, the console prints a link to its trace:

```text
GET /tasks/tsk_9 404: http://localhost:8080/_cadence/traces/req_…
```

Two commands use the explorer from a second terminal. `cadence trace` writes a trace as text:

```sh
dart run cadence_cli:cadence trace <requestId>
```

`cadence explain` sends a dry run: the request goes through every step up to the handler, but the handler does not run, no idempotency key is claimed, and the unit of work rolls back. Nothing changes. An empty title stops at `from_content` with `422`; a correct title gets to the handler, and no task is made.

```sh
echo '{"title":""}' > body.json
dart run cadence_cli:cadence explain POST /tasks --body body.json
```

The command writes the trace, and its exit code is 1 if a step stops the request before the handler. Both commands use `http://localhost:8080`; set `PORT` or give `--url` for another address. The explorer and these commands exist only in `cadence dev`: an app with these routes does not build in production.

## Walkthrough

Run these in a second terminal while the server runs.

**1. Make a task.** The response is `202 Accepted`, not `201`: the command is done on the write side, but the read model gets the task a moment later. The body has the version of the change, and `Location` is the query resource.

```sh
curl -i -X POST localhost:8080/tasks -H 'content-type: application/json' -d '{"title":"Buy milk"}'
```

```
HTTP/1.1 202 Accepted
location: /tasks/tsk_1

{"taskId":"tsk_1","version":1}
```

The server log shows the command, then the response, then the projection. The projection is a side effect of the command: it runs after the response, from the event.

```
INFO  req_42f9… POST /tasks task.changed taskId=tsk_1 change=created taskVersion=1
INFO  req_42f9… POST /tasks 202 at is_done endpoint=CreateTask …
INFO  req_42f9… POST /tasks projection.updated taskId=tsk_1 change=created taskVersion=1
```

**2. Read it.** The query reads the read model. The `ETag` is the id and the version.

```sh
curl -i localhost:8080/tasks/tsk_1
```

```
HTTP/1.1 200 OK
etag: "tsk_1.1"

{"taskId":"tsk_1","title":"Buy milk","done":false,"version":1}
```

**3. Mark it done.** `UpdateTask` needs `If-Match`. The write side and the read side give the same `ETag` for the same version, so the tag of the query works here. The write side checks it against the write model.

```sh
curl -i -X PUT localhost:8080/tasks/tsk_1 -H 'content-type: application/json' \
  -H 'if-match: "tsk_1.1"' -d '{"title":"Buy milk","done":true}'
```

```
HTTP/1.1 202 Accepted
location: /tasks/tsk_1

{"taskId":"tsk_1","version":2}
```

Send the same request again: the tag is old now, so the response is `412 Precondition Failed`, and nothing changes. With no `If-Match`, the response is `428`.

**4. Break a rule of the write model.** A task that is done keeps its title. The command handler checks this against the write model, so the response is `409`, and no event is recorded. The read model does not change.

```sh
curl -i -X PUT localhost:8080/tasks/tsk_1 -H 'content-type: application/json' \
  -H 'if-match: "tsk_1.2"' -d '{"title":"Buy tea","done":true}'
```

```
HTTP/1.1 409 Conflict

{"type":"about:blank","title":"The request conflicts with the current state","status":409,…,"issues":[{"code":"cadence.conflict","source":"body","pointer":"/body/title","message":"task_done",…,"hint":{"because":"a task that is done keeps its title"}}]}
```

**5. List the tasks.** The list is sorted by title, a page at a time. Give `cursor` with the `next` value of a page to get the next page.

```sh
curl 'localhost:8080/tasks?limit=1'
```

```
{"items":[{"taskId":"tsk_1","title":"Buy milk","done":true,"version":2}],"page":{"limit":1,"next":null,"prev":null}}
```

**6. Delete it.** The delete is a change too: it has a version and an event. After the projection, the query gives `404`.

```sh
curl -i -X DELETE localhost:8080/tasks/tsk_1
curl -i localhost:8080/tasks/tsk_1
```

```
HTTP/1.1 202 Accepted

{"taskId":"tsk_1","version":3}

HTTP/1.1 404 Not Found
```

The log has one `task.changed` line and one `projection.updated` line for each of the three commands:

```
INFO  req_42f9… POST /tasks task.changed taskId=tsk_1 change=created taskVersion=1
INFO  req_42f9… POST /tasks projection.updated taskId=tsk_1 change=created taskVersion=1
INFO  req_f1fa… PUT /tasks/tsk_1 task.changed taskId=tsk_1 change=updated taskVersion=2
INFO  req_f1fa… PUT /tasks/tsk_1 projection.updated taskId=tsk_1 change=updated taskVersion=2
INFO  req_a588… DELETE /tasks/tsk_1 task.changed taskId=tsk_1 change=deleted taskVersion=3
INFO  req_a588… DELETE /tasks/tsk_1 projection.updated taskId=tsk_1 change=deleted taskVersion=3
```

## How the projection works

Every change goes the same way:

1. The command handler loads the task from the write model and checks the request against it. If a check fails, the handler rejects the request. No event is recorded, and the read model does not change.
2. The handler saves the new version of the task and records `TaskChanged` with `ctx.effects.record`. It never touches the read model.
3. The engine adds the event to the outbox in the same transaction as the change. If the transaction rolls back, the event goes with it.
4. After the response, the engine delivers the event, because `TaskChanged` is an eager outbox effect. The handler of the effect is the `TaskProjector`, in [read/task_projector.dart](cqrs_service/lib/read/task_projector.dart). It runs in its own transaction, and the outbox marks the event delivered in the same transaction.
5. If that delivery fails, or the process stops first, the event stays in the outbox. The relay delivers it later.

The projector is the only code that writes the read model. The outbox delivers an event at least once, so the projector must be safe to repeat:

- It keeps the effect id (`ctx.effectId`) of each event that it applied. An event with a known effect id changes nothing.
- It keeps the version of each task. An event with the same or an older version changes nothing. The events of one task have the task id as their ordering key, so the relay delivers them in order, but the check costs nothing.
- A deleted task stays in the read model as a deleted view. Thus a late event cannot bring it back.

## Read your own writes

The read model is behind the write model for a short time after each command. This is eventual consistency: a client that queries right after a command can get the old version, or `404` for a new task. A client that must see its own change has two ways to wait:

- **`minVersion`.** Each command gives the version of its change. Ask for it: `GET /tasks/tsk_1?minVersion=2`. If the read model has an older version, the response is `503` with `Retry-After: 1`. Wait, and ask again.
- **`If-None-Match`.** Send the `ETag` that you had before the command. While the read model has that version, the response is `304`. When the projection applies the change, the response is `200` with the new version.

On one server with the eager delivery, the projection is usually done before the client sends its next request. The wait matters when the relay delivers the event: after a failure, after a restart, or when the read model is in another process.

## When CQRS is not worth it

The split costs something: two models, an event for each change, a projector to keep idempotent, and clients that must handle a read model that is behind. Use it when the two sides really differ, for example:

- The reads need a shape that the writes do not, such as a denormalized list, a search index or a cache in another store.
- The reads and the writes scale differently, or must fail separately.
- Other parts of the system also need the events.

For a small service with one database, a plain handler that writes and reads the same rows in one transaction is simpler and is consistent at once. The [shop example](../shop/README.md) works this way. Start there, and add a projection only for the reads that need it.

## How the code is laid out

```
cqrs_contracts/lib/tasks/
  task_commands.dart     CreateTask, UpdateTask, DeleteTask
  task_queries.dart      GetTask, ListTasks, OutgoingTask
  task_changed.dart      the event TaskChanged
  outgoing_change.dart   the 202 body of a command: the id and the version
cqrs_service/lib/
  tasks/                 the write model and the command handlers
  read/                  the read model, the projector and the query handlers
  todo_database.dart     the database in memory, with transactions
  todo_outbox_store.dart the outbox on that database
  build_todo_app.dart    the routes, the effect route of TaskChanged and the unit of work
cqrs_service/bin/server.dart
```

To read the code, start with the comment at the top of [cqrs_service.dart](cqrs_service/lib/cqrs_service.dart). It
follows one command from the request to the query, and names the file of each step. Each file starts with a
comment that tells where it fits, and [cqrs_contracts.dart](cqrs_contracts/lib/cqrs_contracts.dart) does the same
for the contracts.

## Tests

```sh
cd examples/cqrs/cqrs_service
dart test
```

- [commands_test.dart](cqrs_service/test/commands_test.dart): each command records its event, checked with `isRecordedEffect`, and a rejected command records none.
- [projection_test.dart](cqrs_service/test/projection_test.dart): with `AfterResponseMode.deferred`, a query sees the read model before and after the projection; `minVersion` and `If-None-Match` wait for it; the relay projects an event that the engine did not deliver; a replayed event changes nothing.
- [todo_app_test.dart](cqrs_service/test/todo_app_test.dart): the real app on the database in memory, and the transactions of that database.
