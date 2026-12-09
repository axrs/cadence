import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_sqlite/cadence_sqlite.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// A [SqliteJobStore] on one open transaction that writes. [close] rolls the transaction back.
final class SqliteJobStoreUnderTest implements JobStoreUnderTest {
  SqliteJobStoreUnderTest(this._tx, this._clock) : store = SqliteJobStore(_tx, clock: _clock);

  final SqliteTx _tx;
  final MkClock _clock;

  @override
  final SqliteJobStore store;

  @override
  DateTime get now => _clock.now();

  @override
  void advance(Duration duration) => _clock.advance(duration);

  @override
  Future<void> close() => _tx.rollback();
}

const kWrite = WorkOptions(readOnly: false);
const kLease = Duration(minutes: 1);

/// A job of SendEmail with the [id], due at [now].
QueuedJob _sendEmail(String id, DateTime now) =>
    QueuedJob(jobId: JobId(id), name: 'SendEmail', input: const <String, Object?>{}, enqueuedAt: now, dueAt: now);

void main() {
  late Directory dir;
  late SqliteDatabase db;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cadence_sqlite_jobs_');
    db = (await SqliteDatabase.open('${dir.path}/app.db')).valueOrNull!;
    await db.writer.script(File('lib/sql/sqlite/cadence_jobs.sql').readAsStringSync());
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<SqliteTx> begin() async =>
      (await SqliteTx.begin(db, kWrite, queueTimeout: const Duration(seconds: 5))).valueOrNull!;

  runJobStoreConformance(
    'SqliteJobStore',
    () async => SqliteJobStoreUnderTest(await begin(), MkClock(DateTime.utc(2026, 12, 6, 12))),
  );

  test('two workers at the same time claim each job one time', () async {
    final clock = MkClock(DateTime.utc(2026, 12, 6, 12));
    final setup = SqliteJobStore(await begin(), clock: clock);
    await Future.forEach([
      'a',
      'b',
      'c',
      'd',
    ], (id) async => expect(await setup.enqueue(_sendEmail(id, clock.now())), isPass()));
    await setup.tx.commit();

    Future<List<String>> worker() async {
      final store = SqliteJobStore(await begin(), clock: clock);
      final jobs = (await store.claim(queue: 'standard', limit: 3, lease: kLease)).valueOrNull ?? const [];
      await store.tx.commit();
      return jobs.map((job) => job.job.jobId).toList();
    }

    final both = await Future.wait([worker(), worker()]);
    expect(both.expand((ids) => ids).toList()..sort(), ['a', 'b', 'c', 'd']);
  });

  test('a slot of a scheduled job keeps its time to the microsecond', () async {
    final clock = MkClock(DateTime.utc(2026, 12, 6, 12));
    final store = SqliteJobStore(await begin(), clock: clock);
    final slot = DateTime.utc(2026, 12, 6, 11, 59, 0, 0, 7);
    await store.enqueue(
      QueuedJob(
        jobId: const JobId('Report@slot'),
        name: 'Report',
        input: const <String, Object?>{},
        enqueuedAt: clock.now(),
        dueAt: slot,
        scheduledFor: slot,
      ),
    );
    final last = (await store.lastScheduled('Report')).valueOrNull;
    expect((last?.slot, last?.state), (slot, JobState.queued));
    await store.tx.rollback();
  });
}
