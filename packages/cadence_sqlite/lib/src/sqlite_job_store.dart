/// The queue of the jobs in a SQLite table.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'sqlite_tx.dart';

/// A [JobStore] on the table `cadence_jobs`, in the transaction of a work.
///
/// - [enqueue] adds a job in the transaction. A second job with the same `jobId`, or a second slot of a scheduled job
///   with the same name and time, is not added. The table has a unique key for each.
/// - [claim] marks the jobs that it gives as claimed, with a lease. The writes of SQLite go one after the other, so
///   two workers do not claim the same job. Commit the work of the claim, so that the lease is visible. If a worker
///   stops, another worker claims the job when the lease ends.
/// - [finish], [requeue] and [dead] record the result of an attempt.
///
/// The store writes, so use it only in a work that writes.
///
/// Make the table with the file `lib/sql/sqlite/cadence_jobs.sql` of this package. Copy the file into the
/// migrations of your service, and apply it with your migration tool, for example Flyway.
final class SqliteJobStore implements JobStore {
  /// Makes the store on the transaction [tx] of a work.
  ///
  /// If you give [work], the store calls `work.check()` before each call. The [clock] gives the time of a claim.
  const SqliteJobStore(this.tx, {Work<Object?>? work, Clock clock = const Clock.system()})
    : _work = work,
      _clock = clock;

  /// The transaction of the work.
  final SqliteTx tx;

  final Work<Object?>? _work;
  final Clock _clock;

  static const _columns =
      'job_id, name, input, queue, dedupe_key, request_id, trace_id, traceparent, scheduled_for, enqueued_at, due_at';

  // `INSERT OR IGNORE` also covers the unique key of a slot.
  static const _enqueue =
      '''
INSERT OR IGNORE INTO cadence_jobs ($_columns, ready_at)
SELECT ?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?11
WHERE ?5 IS NULL OR NOT EXISTS (
  SELECT 1 FROM cadence_jobs WHERE name = ?2 AND dedupe_key = ?5 AND state IN ('queued', 'claimed'))''';

  // ?1 queue, ?2 now, ?3 limit, ?4 end of the lease.
  // A job is free if it is queued and ready, or claimed with an ended lease.
  static const _claim = '''
UPDATE cadence_jobs SET state = 'claimed', lease_until = ?4, attempts = attempts + 1
WHERE job_id IN (
  SELECT job_id FROM cadence_jobs
  WHERE queue = ?1 AND state IN ('queued', 'claimed')
    AND CASE WHEN state = 'queued' THEN ready_at <= ?2 ELSE lease_until < ?2 END
  ORDER BY ready_at, job_id
  LIMIT ?3
)
RETURNING $_columns, ready_at, attempts, issues''';

  static const _finish = '''
UPDATE cadence_jobs SET state = ?2, note = ?3, lease_until = NULL
WHERE job_id = ?1 AND (?4 IS NULL OR (state = CASE WHEN ?4 = 0 THEN 'queued' ELSE 'claimed' END AND attempts = ?4)) RETURNING 1 AS done''';

  static const _requeue = '''
UPDATE cadence_jobs SET state = 'queued', ready_at = ?2, lease_until = NULL,
  issues = coalesce(?3, issues), attempts = attempts - ?4
WHERE job_id = ?1 AND (?5 IS NULL OR (state = CASE WHEN ?5 = 0 THEN 'queued' ELSE 'claimed' END AND attempts = ?5)) RETURNING 1 AS done''';

  static const _dead = '''
UPDATE cadence_jobs SET state = 'dead', lease_until = NULL, issues = ?2
WHERE job_id = ?1 AND (?3 IS NULL OR (state = CASE WHEN ?3 = 0 THEN 'queued' ELSE 'claimed' END AND attempts = ?3)) RETURNING 1 AS done''';

  static const _lastScheduled = '''
SELECT scheduled_for, state,
  (SELECT min(scheduled_for) FROM cadence_jobs
   WHERE name = ?1 AND scheduled_for IS NOT NULL AND state IN ('queued', 'claimed')) AS open_slot
FROM cadence_jobs
WHERE name = ?1 AND scheduled_for IS NOT NULL
ORDER BY scheduled_for DESC
LIMIT 1''';

  /// Adds the [job] as a queued job in the transaction.
  ///
  /// The store can have a job with the same `jobId`, or a job with the same name and `scheduledFor`. Then the method
  /// gives `Pass` and does not add the job. If a queued or claimed job has the same name and `dedupeKey`, also gives
  /// `Pass` and does not add the job (D154). If the input is not Data, gives the `Fail` of the JSON codec.
  @override
  Future<Checked<void>> enqueue(QueuedJob job) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final String input;
    switch (StoredData.toText(job.input)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        input = value;
    }
    final added = await tx.execute(_enqueue, parameters: _rowOf(input, job));
    return switch (added) {
      Fail(:final issues) => Fail(issues),
      Pass() => Checked.ok,
    };
  }

  /// Claims a maximum of [limit] free jobs of the [queue], in the sequence of the time from which they are ready.
  ///
  /// The input of a job is the JSON value of the row. The issues of the last failed attempt have the kind
  /// `StoredIssue`.
  @override
  Future<Checked<List<ClaimedJob>>> claim({required String queue, required int limit, required Duration lease}) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final now = _clock.now().toUtc();
    final claimed = await tx.execute(_claim, parameters: [queue, _us(now), limit, _us(now.add(lease))]);
    return claimed.map((result) {
      final rows = [...result.rows]..sort(_bySequence);
      // `RETURNING` does not keep the sequence of the claim.
      return [for (final row in rows) _claimedOf(row)];
    });
  }

  /// Records that the job [jobId] is `JobState.done` or `JobState.cancelled`, with an optional [note]. If there is
  /// no job [jobId], gives `Fail` with `NotFound`.
  @override
  Future<Checked<void>> finish(JobId jobId, {required JobState state, String? note, int? attempt}) =>
      _change(_finish, jobId, [state.name, note, attempt], attempt: attempt);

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
  }) => _change(_requeue, jobId, [
    _us(at),
    switch (issues) {
      final Issues some => _issuesText(some),
      null => null,
    },
    if (countsAttempt) 0 else 1,
    attempt,
  ], attempt: attempt);

  /// Records that the job [jobId] is dead, with its [issues]. If there is no job [jobId], gives `Fail` with
  /// `NotFound`.
  @override
  Future<Checked<void>> dead(JobId jobId, {required Issues issues, int? attempt}) =>
      _change(_dead, jobId, [_issuesText(issues), attempt], attempt: attempt);

  @override
  Future<Checked<ScheduledRun?>> lastScheduled(String name) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final found = await tx.execute(_lastScheduled, parameters: [name]);
    return found.map(
      (result) => switch (result.rows.firstOrNull) {
        {'scheduled_for': final int slot, 'state': final String state, 'open_slot': final int? openSlot} =>
          ScheduledRun(
            _time(slot),
            JobState.values.byName(state),
            openSlot: openSlot == null ? null : _time(openSlot),
          ),
        _ => null,
      },
    );
  }

  /// Runs the [statement] that changes the job [jobId]. If it changes no row, gives `Fail`: with `Conflict` if the
  /// change had an [attempt], else with `NotFound`.
  Future<Checked<void>> _change(String statement, String jobId, List<Object?> parameters, {int? attempt}) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final changed = await tx.execute(statement, parameters: [jobId, ...parameters]);
    return changed.andThen(
      (result) => result.rows.isNotEmpty
          ? Checked.ok
          : Fail(Issues.single(attempt == null ? NotFound('job', id: jobId) : JobStore.claimLost)),
    );
  }

  static String? _issuesText(Issues issues) => StoredData.toText(StoredIssue.toJson(issues)).valueOrNull;

  /// Gives the parameters of the statement `_enqueue` for the [job], with its [input] as JSON text.
  static List<Object?> _rowOf(String input, QueuedJob job) => [
    job.jobId,
    job.name,
    input,
    job.queue,
    job.dedupeKey,
    job.requestId,
    job.traceId,
    job.traceparent,
    switch (job.scheduledFor) {
      final DateTime slot => _us(slot),
      null => null,
    },
    _us(job.enqueuedAt),
    _us(job.dueAt),
  ];

  static int _us(DateTime time) => time.toUtc().microsecondsSinceEpoch;

  static DateTime _time(Object? us) => .fromMicrosecondsSinceEpoch(us is int ? us : 0, isUtc: true);

  static ClaimedJob _claimedOf(Map<String, Object?> row) => .new(
    QueuedJob(
      jobId: JobId(row['job_id'] as String? ?? ''),
      name: row['name'] as String? ?? '',
      input: StoredData.fromText(row['input']),
      enqueuedAt: _time(row['enqueued_at']),
      dueAt: _time(row['due_at']),
      queue: row['queue'] as String? ?? '',
      dedupeKey: row['dedupe_key'] as String?,
      requestId: _requestIdOf(row['request_id']),
      traceId: row['trace_id'] as String?,
      traceparent: row['traceparent'] as String?,
      scheduledFor: switch (row['scheduled_for']) {
        final int slot => _time(slot),
        _ => null,
      },
    ),
    attempt: row['attempts'] as int? ?? 0,
    issues: StoredIssue.fromJson(StoredData.fromText(row['issues'])),
  );

  static int _bySequence(Map<String, Object?> a, Map<String, Object?> b) {
    final order = (a['ready_at'] as int? ?? 0).compareTo(b['ready_at'] as int? ?? 0);
    return order != 0 ? order : (a['job_id'] as String? ?? '').compareTo(b['job_id'] as String? ?? '');
  }

  @override
  String toString() => 'SqliteJobStore($tx)';
}

/// Gives the request id of the stored [value], or `null` if the value is not a text.
RequestId? _requestIdOf(Object? value) => value is String ? RequestId(value) : null;
