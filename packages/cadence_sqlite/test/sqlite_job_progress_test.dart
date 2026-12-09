import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sqlite/cadence_sqlite.dart';
import 'package:test/test.dart';

/// The dependencies of one work: the job store and the outbox in the transaction of the work. Outside a work, the
/// stores are `null`. The test does not use them there.
final class JobDeps {
  const JobDeps(this.jobs, this.outbox);

  final SqliteJobStore? jobs;
  final SqliteOutboxStore? outbox;
}

/// The time of each progress call of the job.
final progressWaits = <Duration>[];

/// Tells a progress, and gives the location of the file.
final class ExportHandler extends JobHandler<String> {
  const ExportHandler();

  @override
  Future<Checked<JobOutcome>> run(String job, JobContext ctx) async {
    final watch = Stopwatch()..start();
    await ctx.progress(0.5, message: 'half');
    progressWaits.add(watch.elapsed);
    return Pass(JobOutcome.done(location: Uri.parse('/files/$job.csv')));
  }
}

String _same(String value) => value;

JobHandler<String> _create(JobDeps _) => const ExportHandler();

const export = Job<String, JobDeps>(
  name: 'Export',
  incoming: Contract<String>(name: 'IncomingMonth', schema: TextRule(minLength: 1), toData: _same),
  create: _create,
);

/// The app of the [export] job on [db], with the store of the [operations].
Checked<App<SqliteDatabase, JobDeps>> _appOf(
  SqliteDatabase db,
  InMemoryOperationStore operations, {
  required Duration queueTimeout,
}) => App.build<SqliteDatabase, JobDeps>(
  routes: const [],
  root: db,
  work: SqliteUnitOfWork(
    database: (db) => db,
    bind: (db, tx, work) => JobDeps(SqliteJobStore(tx, work: work), SqliteOutboxStore(tx, work: work)),
    unbound: (_) => const JobDeps(null, null),
    queueTimeout: queueTimeout,
  ),
  effects: EffectHandling(outbox: (deps) => deps.outbox!),
  jobs: Jobs(registry: JobRegistry([export]), store: (deps) => deps.jobs!),
  operations: (_) => operations,
);

/// Adds the job job_1 of [export] for 2026-11, due at [now], in a transaction of its own.
Future<Checked<void>> _enqueueExport(SqliteDatabase db, DateTime now, {required Duration queueTimeout}) async {
  final tx = (await SqliteTx.begin(db, const WorkOptions(), queueTimeout: queueTimeout)).valueOrNull!;
  final queued = QueuedJob(jobId: const JobId('job_1'), name: 'Export', input: '2026-11', enqueuedAt: now, dueAt: now);
  final enqueued = await SqliteJobStore(tx).enqueue(queued);
  return enqueued.isPass ? tx.commit() : enqueued;
}

void main() {
  late Directory dir;
  late SqliteDatabase db;

  setUp(() async {
    progressWaits.clear();
    dir = await Directory.systemTemp.createTemp('cadence_sqlite_progress_');
    db = (await SqliteDatabase.open('${dir.path}/app.db')).valueOrNull!;
    for (final table in ['cadence_jobs', 'cadence_outbox']) {
      await db.writer.script(File('lib/sql/sqlite/$table.sql').readAsStringSync());
    }
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  test('a progress under the single write connection does not wait for the queue, and the state is final', () async {
    const queueTimeout = Duration(seconds: 2);
    final operations = InMemoryOperationStore();
    final built = _appOf(db, operations, queueTimeout: queueTimeout);
    expect(built.issuesOrNull, isNull);
    final app = built.valueOrNull!;
    final now = DateTime.now().toUtc();
    await operations.create(StoredOperation(OperationStatus.pending('job_1', 'Export', now)));
    expect(await _enqueueExport(db, now, queueTimeout: queueTimeout), isA<Pass<void>>());

    final watch = Stopwatch()..start();
    final report = (await JobRunner.of(app).runOnce()).valueOrNull!;
    expect(watch.elapsed, lessThan(queueTimeout), reason: 'the job does not wait for the write connection');
    expect(report.results.map((result) => result.decision.next), [JobNext.done]);
    expect(progressWaits.single, lessThan(const Duration(milliseconds: 500)));
    final status = operations.operations['job_1']!.status;
    expect((status.state, status.location), (OperationState.succeeded, Uri.parse('/files/2026-11.csv')));
  });
}
