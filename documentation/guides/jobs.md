# Background jobs and schedules

Do slow or unreliable work after the response: send an email, call a slow service, clean old data each night. A
job retries with backoff, and a job that cannot pass goes to the dead letters.

For complete services that you can run, see the recipes
[A scheduled export to download](../cookbook/scheduled-export.md),
[A webhook that starts a job](../cookbook/webhook-to-job.md) and [A saga across two effects](../cookbook/saga.md).

## When to use it

| The work | Use |
|---|---|
| Fast, and part of the answer | The handler |
| A message to a system after the commit, with no retries of its own | An [effect](../tutorial/step-07.md#effects) |
| Slow, or a call that can fail and must retry | A job |
| At fixed times | A scheduled job |
| Slow, and the client waits for the result | A [long-running operation](long-running-operations.md): a job with a status resource |

## Setup

A job has a stable name, a contract for its input, and a handler. The input goes into the queue as Data, and the
runner parses it before each attempt:

<!-- sample: ../samples/lib/guides/jobs.dart#job -->
```dart
/// The input of the job: the address of a new member.
typedef IncomingWelcome = ({String email});

Checked<IncomingWelcome> _readWelcome(ObjectReader f) {
  final email = f.required('email', const TextRule(minLength: 3, maxLength: 254));
  return f.build(() => (email: email.value));
}

/// Sends the welcome email. The input goes into the queue as Data, so the job has a contract.
const sendWelcome = Job<IncomingWelcome, MailDeps>(
  name: 'SendWelcome',
  incoming: Contract(name: 'IncomingWelcome', schema: ObjectRule(_readWelcome), toData: _welcomeData),
  create: SendWelcomeHandler.new,
  retry: RetryPolicy(
    maxAttempts: 5,
    backoff: Backoff.exponential(first: Duration(seconds: 10), max: Duration(minutes: 10)),
  ),
  timeout: Duration(seconds: 30),
);

Object? _welcomeData(IncomingWelcome welcome) => {'email': welcome.email};

/// Sends one welcome email. The id of the job is the same in each attempt, so it is the idempotency key.
final class SendWelcomeHandler extends JobHandler<IncomingWelcome> {
  /// Makes the handler.
  SendWelcomeHandler(this.deps);

  /// The dependencies of the job.
  final MailDeps deps;

  @override
  Future<Checked<JobOutcome>> run(IncomingWelcome input, JobContext ctx) async =>
      (await deps.mailer.send(input.email, 'welcome', key: ctx.jobId)).map((_) => const JobOutcome.done());
}
```

The id of a job is the same in each attempt. Give it to the service as the idempotency key, so that a retry does not
send the email two times.

A handler records the job as an effect. It never calls a queue. If the request rolls back, the job does not exist:

<!-- sample: ../samples/lib/guides/jobs.dart#enqueue -->
```dart
/// Records the job as an effect. If the request rolls back, the job does not exist.
final class JoinHandler extends ActionHandler<IncomingJoin> {
  /// Makes the handler.
  const JoinHandler();

  @override
  Future<Reply> handle(IncomingJoin incoming, RequestContext ctx) async {
    ctx.effects.enqueue(sendWelcome, (email: incoming.email));
    return Reply.accepted();
  }
}
```

A scheduled job runs at the slots of its schedule. Its input is the slot:

<!-- sample: ../samples/lib/guides/jobs.dart#schedule -->
```dart
/// Runs at 03:00 each night in Brisbane. The input is the slot: the time that the run is for.
const nightlyCleanup = ScheduledJob<MailDeps>(
  name: 'NightlyCleanup',
  schedule: Schedule.cron('0 3 * * *', zone: 'Australia/Brisbane'),
  create: CleanupHandler.new,
);

/// Records the slot of each run.
final class CleanupHandler extends JobHandler<DateTime> {
  /// Makes the handler.
  CleanupHandler(this.deps);

  /// The dependencies of the job.
  final MailDeps deps;

  @override
  Future<Checked<JobOutcome>> run(DateTime slot, JobContext ctx) async {
    deps.cleanups.add(slot);
    return const Pass(JobOutcome.done());
  }
}
```

Give each job to the app:

```dart
App.build(jobs: Jobs(registry: mailJobs), …);
```

On a shelf server, `serveShelf(build, jobs: true)` runs the workers and the scheduler in the server process. On
AWS Lambda, an SQS queue and EventBridge Scheduler start the jobs.

| Store | Package | Where it keeps the jobs |
|---|---|---|
| `PgJobStore` | `cadence_sql` | Postgres, in the table of `lib/sql/postgres/cadence_jobs.sql` |
| `SqliteJobStore` | `cadence_sqlite` | SQLite, in the table of `lib/sql/sqlite/cadence_jobs.sql`, for one process |
| `FakeJobStore` | `cadence_test` | In memory, for tests |

Apply the SQL file of the package with your migration tool.

## What happens after an attempt

| Outcome | The unit of work | Next |
|---|---|---|
| `Pass(JobOutcome.done())` | Commits; the effects go out | Nothing |
| `Pass(JobOutcome.cancelled(reason:))` | Commits | Nothing. It is not a dead letter |
| `Pass(JobOutcome.retryLater(after:))` | Commits, so the progress stays | Runs again after `after`. It does not use an attempt |
| `Fail` with only retryable issues | Rolls back | The next attempt, after the backoff |
| Any other `Fail`, or no attempts left | Rolls back | A dead letter |

The retryable issues are `UpstreamFailed`, `UpstreamTimedOut`, `UpstreamUnavailable`, `DeadlineExceeded`,
`Unavailable`, `Conflict` with the reason `concurrent_update`, and `Unexpected` (a throw). A retry does not correct
another issue, for example a `NotFound`.

A dead letter keeps its input and the issues of each attempt. See it in `/_cadence/jobs`, and run it again with
`cadence job retry <jobId>` after you correct the cause.

## Options

| `Job` option | Default | What it does |
|---|---|---|
| `retry` | 5 attempts, from 10 seconds to 10 minutes, with jitter | `RetryPolicy(maxAttempts:, backoff:)`. `RetryPolicy.none()` gives one attempt |
| `timeout` | 1 minute | The time limit of one attempt. A timeout is retryable |
| `queue` | `JobQueue.standard` | A named queue, with its own workers, so a slow job does not stop the others |
| `work` | `WorkScope.attempt` | One unit of work for each attempt. Use `WorkScope.none` for a job that only calls other services |

| `ScheduledJob` option | Default | What it does |
|---|---|---|
| `schedule` | Required | `Schedule.cron(expression, zone:)`, `Schedule.every(interval)` or `Schedule.at(times, zone:)` |
| `overlap` | `Overlap.skip` | If the last run is not finished: `skip`, `queue` (run after it) or `allow` |
| `catchUp` | `CatchUp.latestOnly` | After downtime: `none`, `latestOnly` (one run) or `all` (up to `maxCatchUp`). The overlap rule also applies between the missed slots |

`ctx.effects.enqueue(job, input, delay:, dedupeKey:)` waits before the job runs, and makes a second job with the same
key do nothing while the first job is queued, runs, or waits for a retry. The key is free again when the job is done,
cancelled or dead. In Postgres and SQLite, a unique index keeps this true for two requests at the same time. If your
table is older, change the index `cadence_jobs_dedupe` as `cadence_jobs.sql` says. A job that goes through SQS on
Lambda carries its key, but SQS does not check it. The id of a scheduled run is the name and the slot, so two
schedulers make only one run. A new scheduled job starts at its next slot, and does not run the slots before it.

## Issues and statuses

A job has no HTTP status. The request that records it gets its own status, and the job runs after.

| Case | Result |
|---|---|
| The input does not agree with the contract of the job | The request fails with 500 `ContractViolation`, before the commit |
| The job is not in `App.build(jobs:)` | The request fails with 500 `ContractViolation` |
| The contract of a job changed, and an old input does not parse | The job goes to the dead letters |

## Tests

`MkApp(jobs: Jobs(registry: mailJobs))` keeps the jobs in memory. `app.jobs.runQueued()` runs each job one time,
`runUntilSettled()` moves the clock through each backoff, and `runDue()` runs the scheduler first:

<!-- sample: ../samples/test/jobs_test.dart#test -->
```dart
void main() {
  MkApp<MailDeps> appOf(Mailer mailer, {DateTime? now}) => MkApp(
    routes: memberRoutes,
    deps: MailDeps(mailer),
    jobs: Jobs(registry: mailJobs),
    clock: MkClock(now ?? DateTime.utc(2026, 12, 9, 12)),
  );

  test('a request records the job; the job sends the email', () async {
    final mailer = FakeMailer();
    final app = appOf(mailer);
    expect(await app.send(MkRequest.post('/members', data: {'email': 'ana@example.com'})), hasStatus(202));
    await app.jobs.relay();
    expect(
      app.jobs.queued,
      orderedEquals([isJob(sendWelcome).having((input) => input.email, 'email', 'ana@example.com')]),
    );

    expect(await app.jobs.runQueued(), allJobsDone);
    expect(mailer.sent, [('ana@example.com', 'welcome')]);
  });

  test('a timeout of the mailer retries with backoff, then the email goes', () async {
    final mailer = FakeMailer(failures: 2);
    final app = appOf(mailer);
    await app.jobs.enqueue(sendWelcome, (email: 'bo@example.com'));
    final report = await app.jobs.runUntilSettled(); // Moves the clock through each backoff.
    expect(report.attempts, 3);
    expect(mailer.sent, hasLength(1));
  });

  test('the nightly cleanup runs one time for the latest slot that it missed', () async {
    // 03:00 in Brisbane is 17:00 UTC. The first slot is 30 seconds after the start of the test.
    final app = appOf(FakeMailer(), now: DateTime.utc(2026, 12, 9, 16, 59, 30));
    app.clock.advance(const Duration(minutes: 1));
    expect((await app.jobs.runDue()).ran(nightlyCleanup), hasLength(1));

    // The server stops for three nights. When it starts again, the latest slot runs, one time.
    app.clock.advance(const Duration(days: 3));
    expect((await app.jobs.runDue()).ran(nightlyCleanup), hasLength(1));
    expect(app.deps.cleanups.last, DateTime.utc(2026, 12, 12, 17));
  });

  test('each job contract gives the same input back', () => expectJobContracts(appOf(FakeMailer()).app));

  test('one job handler, with no app', () async {
    final probe = JobProbe(SendWelcomeHandler(MailDeps(FakeMailer())));
    expect(await probe.run((email: 'cy@example.com')), isPass());
  });
}
```

`JobProbe` runs one job handler with no app, as `HandlerProbe` does for a route. `expectJobContracts` checks that
each job contract gives its input back.

## Limits

- A job runs at least one time, not exactly one time. Make each job safe to run again.
- A job can record at most 1 000 effects in one attempt. Split a large job into pages, and return `retryLater` with
  a cursor.
- A named queue has its own workers on shelf. On Lambda, each named queue needs its own SQS queue.
