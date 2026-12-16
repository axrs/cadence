@Timeout(Duration(minutes: 3))
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:cadence_sql/cadence_sql.dart';
import 'package:cadence_sql/testing.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/sql_files.dart';

final start = DateTime.utc(2026, 12, 8, 10);
const lease = Duration(minutes: 1);

/// A [PgJobStore] in a transaction that the test rolls back, for the conformance suite.
final class PgJobStoreUnderTest implements JobStoreUnderTest {
  PgJobStoreUnderTest(this._tx, this._clock) : store = PgJobStore(_tx, clock: _clock);

  final PgTx _tx;
  final MkClock _clock;

  @override
  final PgJobStore store;

  @override
  DateTime get now => _clock.now();

  @override
  void advance(Duration duration) => _clock.advance(duration);

  @override
  Future<void> close() async => _tx.rollback();
}

/// The dependencies of the app: the transaction and the work, or `null` outside a work.
final class Deps {
  Deps(this.tx, this.work);

  final PgTx? tx;
  final Work<Deps>? work;
}

/// The slots that ran, with the name of the instance.
final ran = <String>[];

final class ReportHandler extends JobHandler<DateTime> {
  const ReportHandler(this.instance);

  final String instance;

  @override
  Future<Checked<JobOutcome>> run(DateTime job, JobContext ctx) async {
    ran.add('${job.toIso8601String()} $instance');
    return const Pass(JobOutcome.done());
  }
}

/// An app with the scheduled job `Report` on the [pool]. Each app is one instance of a service.
App<PgPool, Deps> instance(String name, PgPool pool, MkClock clock) => App.build<PgPool, Deps>(
  routes: const [],
  root: pool,
  work: PgUnitOfWork<PgPool, Deps, PgTx>(
    begin: (pool, options) => pool.begin(options),
    bind: (_, tx, work) => Deps(tx, work),
    commit: (tx) => tx.commit(),
    rollback: (tx) => tx.rollback(),
    unbound: (_) => Deps(null, null),
  ),
  effects: EffectHandling(
    outbox: (deps) => PgOutboxStore(deps.tx!, work: deps.work, clock: clock),
    relay: null,
  ),
  jobs: Jobs(
    registry: JobRegistry([
      ScheduledJob<Deps>(
        name: 'Report',
        schedule: const Schedule.every(Duration(minutes: 1)),
        create: (_) => ReportHandler(name),
      ),
    ]),
    store: (deps) => PgJobStore(deps.tx!, work: deps.work, clock: clock),
  ),
).valueOrNull!;

/// Gives `true` when Postgres shows an insert into `cadence_jobs` that waits for a lock, in 5 seconds at most.
Future<bool> _insertWaitsForLock(PgPool pool) async {
  final until = DateTime.now().add(const Duration(seconds: 5));
  while (DateTime.now().isBefore(until)) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final rows = await pool.pool.execute(
      "SELECT count(*) FROM pg_stat_activity WHERE wait_event_type = 'Lock' AND query LIKE 'INSERT INTO cadence_jobs%'",
    );
    if ((rows.first[0]! as int) > 0) return true;
  }
  return false;
}

/// Lets each of the [runners] schedule at the same time, and then run two times. Gives the results of the schedule.
Future<List<Checked<Object?>>> _scheduleAndRun(List<JobRunner<PgPool, Deps>> runners) async {
  final scheduled = await Future.wait(runners.map((runner) => runner.schedule()));
  await Future.wait(runners.map((runner) => runner.runOnce()));
  await Future.wait(runners.map((runner) => runner.runOnce()));
  return scheduled;
}

void main() {
  group('on Postgres', skip: skipWithoutRuntime, () {
    late PgContainer container;
    late PgPool pool;
    late MkClock clock;
    final open = <PgTx>[];

    setUpAll(() async {
      container = await PgContainer.start();
      pool = PgPool.endpoint(container.endpoint, maxConnections: 6, sslMode: .disable);
      await applySqlFiles(pool, ['cadence_jobs.sql', 'cadence_outbox.sql']);
    });
    tearDownAll(() async {
      await pool.close();
      await container.stop();
    });
    setUp(() async {
      clock = MkClock(start);
      ran.clear();
      await pool.pool.execute('TRUNCATE cadence_jobs, cadence_outbox');
    });
    // Roll back each transaction that a test left open. Else the next `TRUNCATE` waits for its locks.
    tearDown(() async {
      for (final tx in open) {
        if (!tx.closed) await tx.rollback();
      }
      open.clear();
    });

    runJobStoreConformance('PgJobStore', () async {
      final tx = (await pool.begin(const WorkOptions())).valueOrNull!;
      open.add(tx);
      return PgJobStoreUnderTest(tx, MkClock(start));
    });

    Future<PgJobStore> storeIn() async {
      final tx = (await pool.begin(const WorkOptions())).valueOrNull!;
      open.add(tx);
      return PgJobStore(tx, clock: clock);
    }

    QueuedJob job(String id, {Object? input}) =>
        QueuedJob(jobId: JobId(id), name: 'SendEmail', input: input ?? {'id': id}, enqueuedAt: start, dueAt: start);

    Future<void> enqueue(List<QueuedJob> jobs) async {
      final store = await storeIn();
      for (final queued in jobs) {
        expect((await store.enqueue(queued)).issuesOrNull, isNull);
      }
      expect((await store.tx.commit()).isPass, isTrue);
    }

    test('two open claims skip the locked jobs, so two workers get different jobs', () async {
      await enqueue([job('a'), job('b'), job('c')]);
      final first = await storeIn();
      final second = await storeIn();
      final one = (await first.claim(queue: 'standard', limit: 2, lease: lease)).valueOrNull!;
      final two = (await second.claim(queue: 'standard', limit: 2, lease: lease)).valueOrNull!;
      expect([for (final c in one) c.job.jobId], ['a', 'b']);
      expect([for (final c in two) c.job.jobId], ['c'], reason: 'the first transaction locked a and b');
    });

    QueuedJob keyed(String id) => QueuedJob(
      jobId: JobId(id),
      name: 'SendEmail',
      input: {'id': id},
      enqueuedAt: start,
      dueAt: start,
      dedupeKey: 'ada',
    );

    Future<List<String>> queuedIds() async {
      final rows = await pool.pool.execute("SELECT job_id FROM cadence_jobs WHERE state = 'queued' ORDER BY job_id");
      return rows.map((row) => row[0]! as String).toList();
    }

    test('two concurrent transactions with the same dedupeKey add one job', () async {
      final first = await storeIn();
      final second = await storeIn();
      expect((await first.enqueue(keyed('a'))).isPass, isTrue);
      // The second insert does not see the uncommitted job. It waits for the first transaction, because of the
      // unique key. Commit the first transaction only when Postgres shows the wait.
      final waiting = second.enqueue(keyed('b'));
      expect(await _insertWaitsForLock(pool), isTrue, reason: 'the second insert waits for the first transaction');
      expect((await first.tx.commit()).isPass, isTrue);
      expect((await waiting).isPass, isTrue, reason: 'a duplicate is not an error');
      expect((await second.tx.commit()).isPass, isTrue);
      expect(await queuedIds(), ['a']);
    });

    test('a claim and a retry keep the dedupeKey, so no new job with the key is added (D154)', () async {
      await enqueue([keyed('a')]);
      final worker = await storeIn();
      final [claimed] = (await worker.claim(queue: 'standard', limit: 1, lease: lease)).valueOrNull!;
      expect(claimed.job.dedupeKey, 'ada', reason: 'the claim gives the key of the job');
      expect((await worker.tx.commit()).isPass, isTrue);
      await enqueue([keyed('b')]);
      final retry = await storeIn();
      expect((await retry.requeue(const JobId('a'), at: start, attempt: 1)).isPass, isTrue);
      expect((await retry.tx.commit()).isPass, isTrue);
      expect(await queuedIds(), ['a'], reason: 'the job a has the key while it runs and after the retry');
      await enqueue([keyed('c')]);
      expect(await queuedIds(), ['a']);
    });

    test('a rolled back claim leaves the job free', () async {
      await enqueue([job('a')]);
      final first = await storeIn();
      expect((await first.claim(queue: 'standard', limit: 1, lease: lease)).valueOrNull, hasLength(1));
      await first.tx.rollback();
      final again = (await (await storeIn()).claim(queue: 'standard', limit: 1, lease: lease)).valueOrNull!;
      expect(again.single.attempt, 1);
    });

    test('the store keeps the input as JSON, so a timestamp becomes text', () async {
      await enqueue([
        job('a', input: {'at': DataTimestamp(start)}),
      ]);
      final claimed = (await (await storeIn()).claim(queue: 'standard', limit: 1, lease: lease)).valueOrNull!;
      expect(claimed.single.job.input, {'at': '2026-12-08T10:00:00.000Z'});
    });

    test('an input that is not Data gives a Fail, and the store adds no job', () async {
      final store = await storeIn();
      expect((await store.enqueue(job('a', input: Object()))).issuesOrNull, isNotNull);
    });

    test('a closed work refuses each call', () async {
      final unit = PgUnitOfWork<PgPool, PgJobStore, PgTx>(
        begin: (pool, options) => pool.begin(options),
        bind: (pool, tx, work) => PgJobStore(tx, work: work),
        commit: (tx) => tx.commit(),
        rollback: (tx) => tx.rollback(),
      );
      final work = (await unit.begin(pool, requestId: 'req_1')).valueOrNull!;
      await work.commit();
      final store = work.deps;
      expect((await store.enqueue(job('a'))).issuesOrNull!.single.kind, isA<WorkClosed>());
      expect((await store.claim(queue: 'standard', limit: 1, lease: lease)).isPass, isFalse);
      expect((await store.finish(const JobId('a'), state: .done)).issuesOrNull!.single.kind, isA<WorkClosed>());
      expect((await store.lastScheduled('Report')).issuesOrNull!.single.kind, isA<WorkClosed>());
    });

    test('with two instances of a service, each scheduled slot runs one time', () async {
      final other = PgPool.endpoint(container.endpoint, maxConnections: 4, sslMode: .disable);
      addTearDown(other.close);
      final runners = [
        JobRunner.of(instance('one', pool, clock), clock: clock),
        JobRunner.of(instance('two', other, clock), clock: clock),
      ];
      await Future.forEach([0, 1, 2], (minute) async {
        clock.advance(start.add(Duration(minutes: minute, seconds: 1)).difference(clock.now()));
        // A scheduler that met the other's insert can fail as a concurrent update. The next call adds nothing.
        expect((await _scheduleAndRun(runners)).where((result) => result.isPass), isNotEmpty);
      });
      final slots = ran.map((line) => line.split(' ').first);
      expect(slots, ['2026-12-08T10:00:00.000Z', '2026-12-08T10:01:00.000Z', '2026-12-08T10:02:00.000Z']);
      final rows = await pool.pool.execute("SELECT count(*), count(*) FILTER (WHERE state = 'done') FROM cadence_jobs");
      expect([...rows.single], [3, 3]);
    });
  });
}
