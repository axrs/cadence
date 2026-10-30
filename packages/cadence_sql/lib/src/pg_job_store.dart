/// The queue of the jobs in a Postgres table.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:postgres/postgres.dart';

import 'json_data.dart';
import 'pg_pool.dart';
import 'stored_issue.dart';

/// A [JobStore] on the table `cadence_jobs`, in the transaction of a work.
///
/// - [enqueue] adds a job in the transaction. A second job with the same `jobId`, or a second slot of a scheduled job
///   with the same name and time, is not added. The table has a unique key for each. Thus when two servers
///   enqueue the same slot, the slot runs one time.
/// - [claim] locks the jobs that it gives with `FOR UPDATE SKIP LOCKED`. Thus two workers do not claim the same job.
///   Each claim has a lease. If a worker stops, an other worker claims the job when the lease ends.
/// - [finish], [requeue] and [dead] record the result of an attempt.
///
/// Make the table before the first job.
///
/// Make the table with the file `lib/sql/postgres/cadence_jobs.sql` of this package. Copy the file into the migrations of
/// your service, and apply it with your migration tool, for example Flyway.
final class PgJobStore implements JobStore {
  /// Makes the store on the transaction [tx] of a work.
  ///
  /// If you give [work], the store calls `work.check()` before each call. The [clock] gives the time of a claim.
  PgJobStore(this.tx, {Work<Object?>? work, Clock clock = const Clock.system()}) : _work = work, _clock = clock;

  /// The transaction of the work.
  final PgTx tx;

  final Work<Object?>? _work;
  final Clock _clock;

  /// The statements that make the table and its indexes, if they are not there.
  ///
  /// The `state` of a job is a name of `JobState`: `queued`, `claimed`, `done`, `cancelled` or `dead`. The `due_at`
  /// is the due time of the enqueue. The `ready_at` is the time from which a worker can claim the job. A `requeue`
  /// changes only `ready_at`.
  ///
  /// Use the file `lib/sql/postgres/cadence_jobs.sql` in a migration. These statements go in a later version.
  static const schema = [
    '''
CREATE TABLE IF NOT EXISTS cadence_jobs (
  job_id text PRIMARY KEY,
  name text NOT NULL,
  input jsonb,
  queue text NOT NULL,
  dedupe_key text,
  request_id text,
  trace_id text,
  traceparent text,
  scheduled_for timestamptz,
  enqueued_at timestamptz NOT NULL,
  due_at timestamptz NOT NULL,
  ready_at timestamptz NOT NULL,
  state text NOT NULL DEFAULT 'queued',
  attempts integer NOT NULL DEFAULT 0,
  lease_until timestamptz,
  issues jsonb,
  note text
)''',
    // A table of an earlier version has no `traceparent` column.
    'ALTER TABLE cadence_jobs ADD COLUMN IF NOT EXISTS traceparent text',
    'CREATE UNIQUE INDEX IF NOT EXISTS cadence_jobs_slot ON cadence_jobs (name, scheduled_for) '
        'WHERE scheduled_for IS NOT NULL',
    'CREATE INDEX IF NOT EXISTS cadence_jobs_open ON cadence_jobs (queue, ready_at, job_id) '
        "WHERE state IN ('queued', 'claimed')",
    'CREATE INDEX IF NOT EXISTS cadence_jobs_dedupe ON cadence_jobs (name, dedupe_key) '
        "WHERE state = 'queued' AND dedupe_key IS NOT NULL",
  ];

  // `ON CONFLICT DO NOTHING` with no target also covers the unique key of a slot.
  static final _enqueue = Sql.named('''
INSERT INTO cadence_jobs (job_id, name, input, queue, dedupe_key, request_id, trace_id, traceparent,
  scheduled_for, enqueued_at, due_at, ready_at)
SELECT @jobId, @name, @input:jsonb, @queue, @dedupeKey::text, @requestId, @traceId, @traceparent,
  @scheduledFor, @enqueuedAt, @dueAt, @dueAt
WHERE @dedupeKey::text IS NULL OR NOT EXISTS (
  SELECT 1 FROM cadence_jobs WHERE name = @name AND dedupe_key = @dedupeKey::text AND state = 'queued')
ON CONFLICT DO NOTHING''');

  // A job is free if it is queued and ready, or claimed with an ended lease.
  static final _claim = Sql.named('''
WITH free AS (
  SELECT job_id FROM cadence_jobs
  WHERE queue = @queue AND state IN ('queued', 'claimed')
    AND CASE WHEN state = 'queued' THEN ready_at <= @now ELSE lease_until < @now END
  ORDER BY ready_at, job_id
  LIMIT @limit
  FOR UPDATE SKIP LOCKED
)
UPDATE cadence_jobs j SET state = 'claimed', lease_until = @leaseUntil, attempts = j.attempts + 1
FROM free WHERE j.job_id = free.job_id
RETURNING j.job_id, j.name, j.input, j.queue, j.dedupe_key, j.request_id, j.trace_id, j.traceparent, j.scheduled_for,
  j.enqueued_at, j.due_at, j.ready_at, j.attempts, j.issues''');

  static final _finish = Sql.named('''
UPDATE cadence_jobs SET state = @state, note = @note::text, lease_until = NULL
WHERE job_id = @jobId RETURNING 1''');

  static final _requeue = Sql.named('''
UPDATE cadence_jobs SET state = 'queued', ready_at = @at, lease_until = NULL,
  issues = coalesce(@issues:jsonb, issues), attempts = attempts - @free
WHERE job_id = @jobId RETURNING 1''');

  static final _dead = Sql.named('''
UPDATE cadence_jobs SET state = 'dead', lease_until = NULL, issues = @issues:jsonb
WHERE job_id = @jobId RETURNING 1''');

  static final _lastScheduled = Sql.named('''
SELECT scheduled_for, state FROM cadence_jobs
WHERE name = @name AND scheduled_for IS NOT NULL
ORDER BY scheduled_for DESC
LIMIT 1''');

  /// Adds the [job] as a queued job in the transaction.
  ///
  /// If the store has a job with the same `jobId`, or a job with the same name and `scheduledFor`, gives `Pass` and
  /// does not add the job. If a queued job has the same name and `dedupeKey`, also gives `Pass` and does not add the
  /// job. Two concurrent transactions can each add a job with the same `dedupeKey`. If the input is not Data, gives
  /// the `Fail` of the JSON codec.
  @override
  Future<Checked<void>> enqueue(QueuedJob job) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final Object? input;
    switch (jsonData(job.input)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        input = value;
    }
    final added = await tx.execute(
      _enqueue,
      parameters: {
        'jobId': job.jobId,
        'name': job.name,
        'input': input,
        'queue': job.queue,
        'dedupeKey': job.dedupeKey,
        'requestId': job.requestId,
        'traceId': job.traceId,
        'traceparent': job.traceparent,
        'scheduledFor': job.scheduledFor?.toUtc(),
        'enqueuedAt': job.enqueuedAt.toUtc(),
        'dueAt': job.dueAt.toUtc(),
      },
    );
    return added.map((_) {});
  }

  /// Claims a maximum of [limit] free jobs of the [queue], in the sequence of the time from which they are ready.
  ///
  /// The jobs that an other open transaction locked are not in the result. The input of a job is the JSON value of
  /// the row. The issues of the last failed attempt have the kind `StoredIssue`.
  @override
  Future<Checked<List<ClaimedJob>>> claim({required String queue, required int limit, required Duration lease}) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final now = _clock.now().toUtc();
    final claimed = await tx.execute(
      _claim,
      parameters: {'queue': queue, 'now': now, 'limit': limit, 'leaseUntil': now.add(lease)},
    );
    return claimed.map((rows) {
      final jobs = [for (final row in rows) _claimedOf(row)];
      // `RETURNING` does not keep the sequence of the claim.
      return [for (final (job, _) in jobs..sort(_bySequence)) job];
    });
  }

  /// Records that the job [jobId] is `JobState.done` or `JobState.cancelled`, with an optional [note]. If there is
  /// no job [jobId], gives `Fail` with `NotFound`.
  @override
  Future<Checked<void>> finish(String jobId, {required JobState state, String? note}) =>
      _change(_finish, jobId, {'state': state.name, 'note': note});

  /// Makes the job [jobId] queued again, and ready [at]. If there is no job [jobId], gives `Fail` with `NotFound`.
  ///
  /// If [issues] is `null`, the job keeps the issues of its last failed attempt.
  @override
  Future<Checked<void>> requeue(String jobId, {required DateTime at, Issues? issues, bool countsAttempt = true}) =>
      _change(_requeue, jobId, {
        'at': at.toUtc(),
        'issues': issues == null ? null : StoredIssue.toJson(issues),
        'free': countsAttempt ? 0 : 1,
      });

  /// Records that the job [jobId] is dead, with its [issues]. If there is no job [jobId], gives `Fail` with
  /// `NotFound`.
  @override
  Future<Checked<void>> dead(String jobId, {required Issues issues}) =>
      _change(_dead, jobId, {'issues': StoredIssue.toJson(issues)});

  @override
  Future<Checked<ScheduledRun?>> lastScheduled(String name) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final found = await tx.execute(_lastScheduled, parameters: {'name': name});
    return found.map((rows) {
      if (rows.isEmpty) return null;
      final [slot, state] = rows.single;
      return ScheduledRun((slot! as DateTime).toUtc(), JobState.values.byName(state! as String));
    });
  }

  Future<Checked<void>> _change(Sql statement, String jobId, Map<String, Object?> parameters) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final changed = await tx.execute(statement, parameters: {'jobId': jobId, ...parameters});
    return changed.andThen((rows) => rows.isEmpty ? Fail(Issues.single(NotFound('job', jobId))) : Checked.ok);
  }

  /// Gives the claimed job of the [row], with its ready time for the sequence.
  static (ClaimedJob, DateTime) _claimedOf(ResultRow row) {
    final [
      jobId,
      name,
      input,
      queue,
      dedupeKey,
      requestId,
      traceId,
      traceparent,
      scheduledFor,
      enqueuedAt,
      dueAt,
      readyAt,
      attempts,
      issues,
    ] = row;
    final job = QueuedJob(
      jobId: jobId! as String,
      name: name! as String,
      input: input,
      enqueuedAt: (enqueuedAt! as DateTime).toUtc(),
      dueAt: (dueAt! as DateTime).toUtc(),
      queue: queue! as String,
      dedupeKey: dedupeKey as String?,
      requestId: requestId as String?,
      traceId: traceId as String?,
      traceparent: traceparent as String?,
      scheduledFor: (scheduledFor as DateTime?)?.toUtc(),
    );
    return (ClaimedJob(job, attempt: attempts! as int, issues: StoredIssue.fromJson(issues)), readyAt! as DateTime);
  }

  static int _bySequence((ClaimedJob, DateTime) a, (ClaimedJob, DateTime) b) {
    final order = a.$2.compareTo(b.$2);
    return order != 0 ? order : a.$1.job.jobId.compareTo(b.$1.job.jobId);
  }
}
