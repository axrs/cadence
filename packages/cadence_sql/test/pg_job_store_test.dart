@Timeout(Duration(minutes: 3))
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Endpoint;
import 'package:cadence_sql/cadence_sql.dart';
import 'package:cadence_sql/testing.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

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
  work: SqlUnitOfWork<PgPool, Deps, PgTx>(
    begin: (pool, options) => pool.begin(options),
    bind: (_, tx, work) => Deps(tx, work),
    commit: (tx) => tx.commit(),
    rollback: (tx) => tx.rollback(),
    unbound: (_) => Deps(null, null),
  ),
  outbox: (deps) => PgOutboxStore(deps.tx!, work: deps.work, clock: clock),
  jobs: JobRegistry([
    ScheduledJob<Deps>(
      name: 'Report',
      schedule: const Schedule.every(Duration(minutes: 1)),
      create: (_) => ReportHandler(name),
    ),
  ]),
  jobStore: (deps) => PgJobStore(deps.tx!, work: deps.work, clock: clock),
  outboxRelay: null,
).valueOrNull!;

void main() {
  group('on Postgres', skip: skipWithoutRuntime, () {
    late PostgresContainer container;
    late PgPool pool;
    late MkClock clock;
    final open = <PgTx>[];

    setUpAll(() async {
      container = await PostgresContainer.start();
      pool = PgPool.endpoint(container.endpoint, maxConnections: 6, sslMode: SslMode.disable);
      for (final statement in [...PgJobStore.schema, ...PgOutboxStore.schema]) {
        await pool.pool.execute(statement);
      }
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
        QueuedJob(jobId: id, name: 'SendEmail', input: input ?? {'id': id}, enqueuedAt: start, dueAt: start);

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
      final unit = SqlUnitOfWork<PgPool, PgJobStore, PgTx>(
        begin: (pool, options) => pool.begin(options),
        bind: (pool, tx, work) => PgJobStore(tx, work: work),
        commit: (tx) => tx.commit(),
        rollback: (tx) => tx.rollback(),
      );
      final work = (await unit.begin(pool, requestId: 'req_1')).valueOrNull!;
      await work.commit();
      final store = work.dependencies;
      expect((await store.enqueue(job('a'))).issuesOrNull!.single.kind, isA<WorkClosed>());
      expect((await store.claim(queue: 'standard', limit: 1, lease: lease)).isPass, isFalse);
      expect((await store.finish('a', state: JobState.done)).issuesOrNull!.single.kind, isA<WorkClosed>());
      expect((await store.lastScheduled('Report')).issuesOrNull!.single.kind, isA<WorkClosed>());
    });

    test('with two instances of a service, each scheduled slot runs one time', () async {
      final other = PgPool.endpoint(container.endpoint, maxConnections: 4, sslMode: SslMode.disable);
      addTearDown(other.close);
      final runners = [
        JobRunner.of(instance('one', pool, clock), clock: clock),
        JobRunner.of(instance('two', other, clock), clock: clock),
      ];
      for (final minute in [0, 1, 2]) {
        clock.advance(start.add(Duration(minutes: minute, seconds: 1)).difference(clock.now()));
        final scheduled = await Future.wait([for (final runner in runners) runner.schedule()]);
        // A scheduler that met the other's insert can fail as a concurrent update. The next call adds nothing.
        expect(scheduled.where((result) => result.isPass), isNotEmpty);
        await Future.wait([for (final runner in runners) runner.runOnce()]);
        await Future.wait([for (final runner in runners) runner.runOnce()]);
      }
      final slots = [for (final line in ran) line.split(' ').first];
      expect(slots, ['2026-12-08T10:00:00.000Z', '2026-12-08T10:01:00.000Z', '2026-12-08T10:02:00.000Z']);
      final rows = await pool.pool.execute("SELECT count(*), count(*) FILTER (WHERE state = 'done') FROM cadence_jobs");
      expect([...rows.single], [3, 3]);
    });
  });
}
