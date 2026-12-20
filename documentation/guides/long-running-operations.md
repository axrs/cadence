# Long-running operations

Start work that takes minutes, answer at once, and let the client read the status until the work ends.

For a complete service that you can run, see the recipe
[An export as a long-running operation](../cookbook/export-operation.md).

## When to use it

| Task | Use |
|---|---|
| A report, an export or an import that takes longer than a request | An operation: `202`, then the status resource |
| Work that the client does not wait for, for example an email | A job with `ctx.effects.enqueue`. See [jobs](jobs.md) |
| A large read that the client gets now | A stream. See [streamed responses](streaming.md) |

## The flow

1. The client sends the request. The handler starts the operation, and the engine answers `202 Accepted`.
2. The `202` has the status of the operation in the body, its URI in `Location`, and the time to wait in
   `Retry-After`.
3. After the commit, a job runs the operation. It writes `running`, its progress, and then the final state.
4. The client reads `GET /operations/{id}` until the state is `succeeded`, `failed` or `cancelled`.
5. A succeeded operation gives the URI of its result in `location`. The client gets the result there, with the
   contract of that resource.

| State | Meaning |
|---|---|
| `pending` | The job waits for a worker |
| `running` | A worker runs the job. `progress` and `message` can tell how far it is |
| `succeeded` | The work is complete. `location` is the URI of the result, if there is one |
| `failed` | The job stopped as a dead letter. `problem` has the title, the status and the issues |
| `cancelled` | A caller cancelled the operation, or the job gave `JobOutcome.cancelled` |

## The job

The work is a normal [job](jobs.md). It tells its progress with `ctx.progress`, and gives the location of its
result with `JobOutcome.done(location:)`:

<!-- sample: ../samples/lib/guides/long_running_operations.dart#job -->
```dart
/// Makes the report of a month. A real job writes the file to a file store.
static final buildReport = Job<String, ReportDeps>(
  name: 'BuildReport',
  incoming: incomingMonth,
  create: (_) => const BuildReportHandler(),
  timeout: const Duration(minutes: 10),
);
```

## Start the operation

Declare the `202` with the contract of the status:

<!-- sample: ../samples/lib/guides/long_running_operations.dart#endpoint -->
```dart
/// `POST /reports/:month`: starts the report, and answers `202` with the status of the operation.
static const startReport = Endpoint.post(
  '/reports/:month',
  name: 'StartReport',
  incoming: RequestContract(name: 'IncomingStartReport', read: _readMonth),
  authentication: .optional,
  idempotency: Idempotency.notApplicable(reason: 'each call starts a new report'),
  responses: {202: ResponseSpec.of(OperationStatus.contract)},
);
```

The handler starts the operation with `ctx.effects.startOperation`, and answers with `Reply.operation`:

<!-- sample: ../samples/lib/guides/long_running_operations.dart#handler -->
```dart
/// Starts the report. The job starts after the commit.
final class StartReportHandler extends ActionHandler<String> {
  /// Makes the handler.
  const StartReportHandler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    final operation = ctx.effects.startOperation(LongRunningOperations.buildReport, incoming);
    return Reply.operation(operation, retryAfter: const Duration(seconds: 5));
  }
}

/// Makes the report. It tells the progress, and gives the location of the file.
final class BuildReportHandler extends JobHandler<String> {
  /// Makes the handler.
  const BuildReportHandler();

  @override
  Future<Checked<JobOutcome>> run(String job, JobContext ctx) async {
    await ctx.progress(0.5, message: 'the orders are read');
    return Pass(JobOutcome.done(location: Uri.parse('/files/report-$job.csv')));
  }
}
```

The operation is an effect. If the request rolls back, the operation and its job do not exist. The engine adds the
pending operation to the store in the work of the request, so the client can read it as soon as it gets the `202`.

## The status resource

`Operations` gives the routes of the status resource. Give the same store to `App.build(operations:)`:

<!-- sample: ../samples/lib/guides/long_running_operations.dart#routes -->
```dart
/// The status resource: `GET` and `DELETE /operations/:operationId`.
static final statusResource = Operations<ReportDeps>(store: (deps) => deps.operations, cancellable: true);

/// The routes of the app.
static final routes = [
  Route<String, ReportDeps>.of(startReport, (_) => const StartReportHandler()),
  ...statusResource.routes,
];

/// Builds the app. The engine adds each pending operation to the store, in the work of the request.
static Checked<SimpleApp<ReportDeps>> build(ReportDeps root, UnitOfWork<ReportDeps, ReportDeps> work) => App.build(
  routes: routes,
  root: root,
  work: work,
  jobs: Jobs(registry: JobRegistry([buildReport])),
  operations: (deps) => deps.operations,
);
```

- Only the caller that started an operation can read it. Another subject or tenant gets `404`, as for an unknown
  id.
- With `cancellable: true`, `DELETE /operations/{id}` cancels an operation that is not finished. If the job did not
  start, it does not run. A finished operation gives `409`.
- If the caller cancels while the job runs, the operation stays `cancelled`: the store never changes a finished
  state, so a later progress or result of the job does not replace it. The job sees the cancel in `ctx.cancelled`
  after its next `ctx.progress`. Check it in a long loop, and return `JobOutcome.cancelled` to stop early.
- `ctx.progress` does not wait for its write. The runner writes the last progress in its own work, one write at a
  time. A store with one write connection, for example SQLite, writes it after the attempt, so the client sees the
  final state there.
- An operation stays in the store until `OperationStore.purge(before:)` removes it. Call it in a
  [scheduled job](jobs.md) with the retention that you want, for example 7 days.

| Store | Use |
|---|---|
| `InMemoryOperationStore` | One process, and tests |
| `PgOperationStore` of `cadence_sql` | Postgres, in the transaction of the work. The table is `lib/sql/postgres/cadence_operations.sql` |

## The Dart client

`CadenceClient.waitFor` reads the status with a backoff, and waits longer if the server gives `Retry-After`:

<!-- sample: ../samples/lib/guides/long_running_operations.dart#client -->
```dart
/// Starts the report of [month] with the Dart client, and waits for its end.
static Future<Uri?> report(CadenceClient client, String month) async {
  final started = await startReport(client, month);
  if (started case treble.Ok(value: Answered(body: final OperationStatus status))) {
    final finished = await client.waitFor(status, timeout: const Duration(minutes: 15));
    if (finished case treble.Ok(value: OperationStatus(state: .succeeded, :final location))) return location;
  }
  return null;
}
```

The result is the finished status, `OperationProblem` if the server gives a problem, or `TimeoutFailure` after the
timeout.

## Tests

`expectOperation` runs the jobs of the app, reads the status at the `Location`, and checks the state:

<!-- sample: ../samples/test/long_running_operations_test.dart#test -->
```dart
void main() {
  final store = InMemoryOperationStore();
  final app = MkApp(
    routes: LongRunningOperations.routes,
    deps: ReportDeps(store),
    jobs: Jobs(registry: JobRegistry([LongRunningOperations.buildReport])),
    operations: store,
  );

  test('POST starts the report, and the status gives the file at the end', () async {
    final started = await app.send(MkRequest.post('/reports/2026-11'));
    expect(started.headers.first('retry-after'), '5');
    final status = await expectOperation(app, started);
    expect(status.location, Uri.parse('/files/report-2026-11.csv'));
  });
}
```

`runOperationStoreConformance` checks a store of your own.

## Limits

- The status has no result Data. A result has its own resource and contract, at `location`.
- There is no push of the result with a webhook or Server-Sent Events. The client reads the status again.
- The stores are `InMemoryOperationStore` and `PgOperationStore`. There is no store on SQLite or DynamoDB: implement
  `OperationStore` for another database.
