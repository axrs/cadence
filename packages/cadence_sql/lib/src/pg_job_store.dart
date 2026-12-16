/// The queue of the jobs in a Postgres table.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:postgres/postgres.dart';

import 'pg_pool.dart';

/// A [JobStore] on the table `cadence_jobs`, in the transaction of a work.
///
/// - [enqueue] adds a job in the transaction. A second job with the same `jobId`, or a second slot of a scheduled job
///   with the same name and time, is not added. The table has a unique key for each. Thus when two servers
///   enqueue the same slot, the slot runs one time. Only one queued or claimed job can have a name and a `dedupeKey`,
///   also when two transactions enqueue it at the same time (D154).
/// - [claim] locks the jobs that it gives with `FOR UPDATE SKIP LOCKED`. Thus two workers do not claim the same job.
///   Each claim has a lease. If a worker stops, another worker claims the job when the lease ends. A claim and a
///   requeue keep the `dedupeKey`, so a new job with the same key is not added while the job runs or waits for a
///   retry. The key is free when the job is done, cancelled or dead.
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

  // `ON CONFLICT DO NOTHING` with no target also covers the unique key of a slot and the unique key of a dedupe key.
  // The `NOT EXISTS` only stops most duplicates early. The unique key stops the duplicates of concurrent transactions.
  static final _enqueue = Sql.named('''
INSERT INTO cadence_jobs (job_id, name, input, queue, dedupe_key, request_id, trace_id, traceparent,
  scheduled_for, enqueued_at, due_at, ready_at)
SELECT @jobId, @name, @input:jsonb, @queue, @dedupeKey::text, @requestId, @traceId, @traceparent,
  @scheduledFor, @enqueuedAt, @dueAt, @dueAt
WHERE @dedupeKey::text IS NULL OR NOT EXISTS (
  SELECT 1 FROM cadence_jobs WHERE name = @name AND dedupe_key = @dedupeKey::text AND state IN ('queued', 'claimed'))
ON CONFLICT DO NOTHING''');

  // A job is free if it is queued and ready, or claimed with an ended lease.
  static final _claim = Sql.named('''
WITH free AS (
  SELECT job_id, dedupe_key FROM cadence_jobs
  WHERE queue = @queue AND state IN ('queued', 'claimed')
    AND CASE WHEN state = 'queued' THEN ready_at <= @now ELSE lease_until < @now END
  ORDER BY ready_at, job_id
  LIMIT @limit
  FOR UPDATE SKIP LOCKED
)
UPDATE cadence_jobs j SET state = 'claimed', lease_until = @leaseUntil, attempts = j.attempts + 1
FROM free WHERE j.job_id = free.job_id
RETURNING j.job_id, j.name, j.input, j.queue, free.dedupe_key, j.request_id, j.trace_id, j.traceparent, j.scheduled_for,
  j.enqueued_at, j.due_at, j.ready_at, j.attempts, j.issues''');

  static final _finish = Sql.named(
    '''
UPDATE cadence_jobs SET state = @state, note = @note::text, lease_until = NULL
WHERE job_id = @jobId AND (@attempt::int IS NULL OR (state = CASE WHEN @attempt::int = 0 THEN 'queued' ELSE 'claimed' END AND attempts = @attempt::int)) RETURNING 1''',
  );

  static final _requeue = Sql.named(
    '''
UPDATE cadence_jobs SET state = 'queued', ready_at = @at, lease_until = NULL,
  issues = coalesce(@issues:jsonb, issues), attempts = attempts - @free
WHERE job_id = @jobId AND (@attempt::int IS NULL OR (state = CASE WHEN @attempt::int = 0 THEN 'queued' ELSE 'claimed' END AND attempts = @attempt::int)) RETURNING 1''',
  );

  static final _dead = Sql.named(
    '''
UPDATE cadence_jobs SET state = 'dead', lease_until = NULL, issues = @issues:jsonb
WHERE job_id = @jobId AND (@attempt::int IS NULL OR (state = CASE WHEN @attempt::int = 0 THEN 'queued' ELSE 'claimed' END AND attempts = @attempt::int)) RETURNING 1''',
  );

  static final _lastScheduled = Sql.named('''
SELECT scheduled_for, state,
  (SELECT min(scheduled_for) FROM cadence_jobs
   WHERE name = @name AND scheduled_for IS NOT NULL AND state IN ('queued', 'claimed')) AS open_slot
FROM cadence_jobs
WHERE name = @name AND scheduled_for IS NOT NULL
ORDER BY scheduled_for DESC
LIMIT 1''');

  /// Adds the [job] as a queued job in the transaction.
  ///
  /// The store can have a job with the same `jobId`, or a job with the same name and `scheduledFor`. Then the method
  /// gives `Pass` and does not add the job. If a queued or claimed job has the same name and `dedupeKey`, also gives
  /// `Pass` and does not add the job. If two concurrent transactions add a job with the same `dedupeKey`, the unique key keeps the
  /// first commit. The second transaction waits for the first, and then does not add its job. If the input is not Data,
  /// gives the
  /// `Fail` of the JSON codec.
  @override
  Future<Checked<void>> enqueue(QueuedJob job) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    switch (StoredData.toJson(job.input)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: final input):
        return (await tx.execute(_enqueue, parameters: _jobParameters(job, input))).map((_) {});
    }
  }

  /// Gives the parameters of the [job], with its [input] as JSON.
  static Map<String, Object?> _jobParameters(QueuedJob job, Object? input) => {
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
  };

  /// Claims a maximum of [limit] free jobs of the [queue], in the sequence of the time from which they are ready.
  ///
  /// The jobs that another open transaction locked are not in the result. The input of a job is the JSON value of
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
  Future<Checked<void>> finish(JobId jobId, {required JobState state, String? note, int? attempt}) =>
      _change(_finish, jobId, {'state': state.name, 'note': note}, attempt: attempt);

  /// Makes the job [jobId] queued again, and ready [at]. If there is no job [jobId], gives `Fail` with `NotFound`.
  ///
  /// If [issues] is `null`, the job keeps the issues of its last failed attempt.
  @override
  Future<Checked<void>> requeue(
    JobId jobId, {
    required DateTime at,
    Issues? issues,
    bool countsAttempt = true,
    int? attempt,
  }) => _change(_requeue, jobId, {
    'at': at.toUtc(),
    'issues': issues == null ? null : StoredIssue.toJson(issues),
    'free': countsAttempt ? 0 : 1,
  }, attempt: attempt);

  /// Records that the job [jobId] is dead, with its [issues]. If there is no job [jobId], gives `Fail` with
  /// `NotFound`.
  @override
  Future<Checked<void>> dead(JobId jobId, {required Issues issues, int? attempt}) =>
      _change(_dead, jobId, {'issues': StoredIssue.toJson(issues)}, attempt: attempt);

  @override
  Future<Checked<ScheduledRun?>> lastScheduled(String name) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final found = await tx.execute(_lastScheduled, parameters: {'name': name});
    return found.map((rows) {
      if (rows.isEmpty) return null;
      final [slot, state, openSlot] = rows.single;
      return ScheduledRun(
        (slot! as DateTime).toUtc(),
        JobState.values.byName(state! as String),
        openSlot: (openSlot as DateTime?)?.toUtc(),
      );
    });
  }

  /// Runs the [statement] that changes the job [jobId]. If it changes no row, gives `Fail`: with `Conflict` if the
  /// change had an [attempt], else with `NotFound`.
  Future<Checked<void>> _change(Sql statement, String jobId, Map<String, Object?> parameters, {int? attempt}) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final changed = await tx.execute(statement, parameters: {'jobId': jobId, 'attempt': attempt, ...parameters});
    return changed.andThen(
      (rows) => rows.isNotEmpty
          ? Checked.ok
          : Fail(Issues.single(attempt == null ? NotFound('job', id: jobId) : JobStore.claimLost)),
    );
  }

  /// Gives the claimed job of the [row], with its ready time for the sequence.
  static (ClaimedJob, DateTime) _claimedOf(ResultRow row) {
    final [jobId, name, input, queue, dedupeKey, requestId, traceId] = row.sublist(0, 7);
    final [traceparent, scheduledFor, enqueuedAt, dueAt, readyAt, attempts, issues] = row.sublist(7);
    final job = QueuedJob(
      jobId: JobId(jobId! as String),
      name: name! as String,
      input: input,
      enqueuedAt: (enqueuedAt! as DateTime).toUtc(),
      dueAt: (dueAt! as DateTime).toUtc(),
      queue: queue! as String,
      dedupeKey: dedupeKey as String?,
      requestId: _requestIdOf(requestId),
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

/// Gives the request id of the stored [value], or `null` if the value is not a text.
RequestId? _requestIdOf(Object? value) => value is String ? RequestId(value) : null;
