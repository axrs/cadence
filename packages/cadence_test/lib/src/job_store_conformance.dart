/// The conformance suite of the job stores.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart';
import 'package:test_api/scaffolding.dart' show group, test, setUp, tearDown;

import 'fake_job_store.dart';
import 'mk_clock.dart';

/// A store in a conformance test, with control of its time.
abstract interface class JobStoreUnderTest {
  /// The store. Each test gets a new, empty store.
  JobStore get store;

  /// The time of the store now. The suite makes the due times of the jobs from it.
  DateTime get now;

  /// Moves the time of the store forward by [duration], so that a job becomes due or a lease ends.
  void advance(Duration duration);

  /// Removes the data of the store after the test.
  Future<void> close();
}

/// Runs the conformance suite on a store that [build] makes. The suite calls [build] one time for each test.
///
/// Each store must pass the suite. The suite checks the rules of `JobStore`:
///
/// - The store keeps each field of a `QueuedJob`, and the input as Data.
/// - A second job with the same `jobId` is not added. Thus a slot of a scheduled job runs one time.
/// - A `dedupeKey` stops a second job with the same name while the first job is queued.
/// - A claim gives the due jobs of one queue, in the sequence of their due time, to a limit.
/// - A claim holds a job for its lease. After the lease, an other claim gets the job with the next attempt.
/// - `finish`, `requeue` and `dead` change the job, and give `NotFound` for a job that is not there.
/// - `lastScheduled` gives the latest slot of a scheduled job, and the state of its run.
///
/// The suite uses one store at a time. Test the concurrent claims of two workers in the tests of the store.
///
/// ```dart
/// runJobStoreConformance('FakeJobStore', () async => FakeJobStoreUnderTest());
/// ```
void runJobStoreConformance(String name, Future<JobStoreUnderTest> Function() build) {
  group('$name job store conformance', () {
    late JobStoreUnderTest underTest;

    setUp(() async => underTest = await build());
    tearDown(() => underTest.close());

    const lease = Duration(minutes: 1);

    JobStore store() => underTest.store;

    QueuedJob job(
      String id, {
      String name = 'SendEmail',
      Duration due = .zero,
      String queue = 'standard',
      String? dedupeKey,
      DateTime? scheduledFor,
    }) => .new(
      jobId: id,
      name: name,
      input: {'to': 'ada@example.com', 'id': id},
      enqueuedAt: underTest.now,
      dueAt: underTest.now.add(due),
      queue: queue,
      dedupeKey: dedupeKey,
      scheduledFor: scheduledFor,
    );

    Future<void> enqueue(QueuedJob job) async => expect(await store().enqueue(job), isA<Pass<void>>());

    Future<List<ClaimedJob>> claim({String queue = 'standard', int limit = 10}) async =>
        switch (await store().claim(queue: queue, limit: limit, lease: lease)) {
          Pass(:final value) => value,
          Fail(:final issues) => fail('claim failed: $issues'),
        };

    Future<List<String>> claimIds({String queue = 'standard', int limit = 10}) async => [
      for (final claimed in await claim(queue: queue, limit: limit)) claimed.job.jobId,
    ];

    Future<void> passes(Future<Checked<void>> call) async => expect(await call, isA<Pass<void>>());

    Future<ClaimedJob> claimOne({String by = 'a worker'}) async => switch (await claim()) {
      [final only] => only,
      final other => fail('$by expected one claimed job, got $other'),
    };

    List<IssueKind> kindsOf(Checked<void> result) => [...?result.issuesOrNull?.map((issue) => issue.kind)];

    test('a claim gives the job with each field, the input as Data, and the attempt 1', () async {
      final slot = DateTime.utc(2026, 12, 8, 10);
      final queued = QueuedJob(
        jobId: 'job_1',
        name: 'SendEmail',
        input: {
          'to': 'ada@example.com',
          'lines': [1, 2.5, true, null, 'text'],
          'nested': {'a': 'b'},
        },
        enqueuedAt: underTest.now,
        dueAt: underTest.now,
        dedupeKey: 'ada',
        requestId: 'req_1',
        traceId: 'trace_1',
        traceparent: '00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01',
        scheduledFor: slot,
      );
      await enqueue(queued);
      final claimed = (await claim()).single;
      expect(claimed.attempt, 1);
      expect(claimed.issues, isNull);
      final got = claimed.job;
      expect(Data.equals(got.input, queued.input), isTrue, reason: 'the input is ${Data.debug(got.input)}');
      expect(
        (got.jobId, got.name, got.queue, got.dedupeKey, got.requestId, got.traceId),
        ('job_1', 'SendEmail', 'standard', 'ada', 'req_1', 'trace_1'),
      );
      expect(got.traceparent, queued.traceparent);
      expect(
        (got.enqueuedAt.isAtSameMomentAs(queued.enqueuedAt), got.dueAt.isAtSameMomentAs(queued.dueAt)),
        (
          true,
          true,
        ),
      );
      expect(got.scheduledFor?.isAtSameMomentAs(slot), isTrue);
    });

    test('a second job with the same jobId is not added', () async {
      await enqueue(job('job_1'));
      await enqueue(job('job_1', due: const Duration(minutes: 5)));
      expect(await claimIds(), ['job_1']);
      expect(await claimIds(), isEmpty);
    });

    test('a dedupeKey stops a second job with the same name while the first job is queued', () async {
      await enqueue(job('job_1', dedupeKey: 'ada'));
      await enqueue(job('job_2', dedupeKey: 'ada'));
      await enqueue(job('job_3', name: 'SendSms', dedupeKey: 'ada'));
      expect(await claimIds(), unorderedEquals(['job_1', 'job_3']));
      await enqueue(job('job_4', dedupeKey: 'ada'));
      expect(await claimIds(), ['job_4'], reason: 'the first job is claimed, so it does not wait in the queue');
    });

    test('a claim gives the due jobs of one queue, in the sequence of their due time, to the limit', () async {
      await enqueue(job('later', due: const Duration(seconds: 30)));
      await enqueue(job('now'));
      await enqueue(job('earlier', due: const Duration(seconds: -30)));
      await enqueue(job('future', due: const Duration(hours: 1)));
      await enqueue(job('email', queue: 'emails'));
      expect(await claimIds(), ['earlier', 'now']);
      underTest.advance(lease + const Duration(seconds: 1));
      expect(await claimIds(limit: 2), ['earlier', 'now'], reason: 'the leases ended');
      expect(await claimIds(limit: 2), ['later']);
      expect(await claimIds(queue: 'emails'), ['email']);
    });

    test('after the lease, an other claim gets the job with the next attempt', () async {
      await enqueue(job('job_1'));
      expect((await claim()).single.attempt, 1);
      underTest.advance(const Duration(seconds: 30));
      expect(await claim(), isEmpty);
      underTest.advance(lease);
      expect((await claim()).single.attempt, 2);
    });

    test('a finished job is not claimed again', () async {
      await enqueue(job('done'));
      await enqueue(job('cancelled'));
      await claim();
      await passes(store().finish('done', state: .done));
      await passes(store().finish('cancelled', state: .cancelled, note: 'the order is closed'));
      underTest.advance(lease * 2);
      expect(await claim(), isEmpty);
    });

    test('requeue makes the job due at the time, with its issues and the next attempt', () async {
      await enqueue(job('job_1'));
      await claim();
      final issues = Issues.single(const UpstreamFailed('mail'));
      await passes(store().requeue('job_1', at: underTest.now.add(const Duration(seconds: 30)), issues: issues));
      expect(await claim(), isEmpty, reason: 'the job is not due');
      underTest.advance(const Duration(seconds: 30));
      final again = (await claim()).single;
      expect((again.attempt, again.issues?.single.code), (2, 'cadence.upstream_failed'));
    });

    test('requeue with countsAttempt false keeps the number of the attempt', () async {
      await enqueue(job('job_1'));
      await claim();
      await passes(store().requeue('job_1', at: underTest.now, countsAttempt: false));
      expect((await claim()).single.attempt, 1);
    });

    test('a dead job is not claimed again', () async {
      await enqueue(job('job_1'));
      await claim();
      await passes(store().dead('job_1', issues: Issues.single(const UpstreamFailed('mail'))));
      underTest.advance(lease * 2);
      expect(await claim(), isEmpty);
    });

    test('a worker whose lease went to another worker cannot change the job', () async {
      await enqueue(job('job_1'));
      final first = await claimOne();
      underTest.advance(lease * 2);
      // After the lease, another worker claims the job.
      final second = await claimOne(by: 'another worker');
      expect((first.attempt, second.attempt), (1, 2));
      final issues = Issues.single(const UpstreamFailed('mail'));
      final late = [
        store().finish('job_1', state: .done, attempt: first.attempt),
        store().requeue('job_1', at: underTest.now, issues: issues, attempt: first.attempt),
        store().dead('job_1', issues: issues, attempt: first.attempt),
      ];
      for (final call in late) {
        expect(kindsOf(await call), [const Conflict(reason: 'claim_lost')]);
      }
      await passes(store().finish('job_1', state: .done, attempt: second.attempt));
      expect(
        kindsOf(await store().finish('job_1', state: .done, attempt: second.attempt)),
        [const Conflict(reason: 'claim_lost')],
        reason: 'a finished job is not claimed',
      );
      underTest.advance(lease * 2);
      expect(await claim(), isEmpty, reason: 'the late worker did not change the finished job');
    });

    test('finish with the attempt 0 changes only a job that is queued and has no attempts', () async {
      await enqueue(job('job_1'));
      await enqueue(job('job_2'));
      await passes(store().finish('job_1', state: .cancelled, attempt: 0));
      await claimOne();
      expect(
        kindsOf(await store().finish('job_2', state: .cancelled, attempt: 0)),
        [const Conflict(reason: 'claim_lost')],
        reason: 'a worker claimed the job',
      );
    });

    test('finish, requeue and dead give NotFound for a job that is not there', () async {
      final calls = [
        store().finish('none', state: .done),
        store().requeue('none', at: underTest.now),
        store().dead('none', issues: Issues.single(const UpstreamFailed('mail'))),
      ];
      for (final call in calls) {
        expect((await call).issuesOrNull?.single.kind, isA<NotFound>());
      }
    });

    test('lastScheduled gives the latest slot of the name, the state of its run, and the oldest open slot', () async {
      expect((await store().lastScheduled('Report')).valueOrNull, isNull);
      final first = DateTime.utc(2026, 12, 8, 9);
      final second = DateTime.utc(2026, 12, 8, 10);
      await enqueue(job('Report@09', name: 'Report', scheduledFor: first));
      await enqueue(job('Report@10', name: 'Report', scheduledFor: second, due: const Duration(hours: 1)));
      await enqueue(job('Other@11', name: 'Other', scheduledFor: DateTime.utc(2026, 12, 8, 11)));
      await enqueue(job('plain', name: 'Report'));
      expect((await store().lastScheduled('Report')).valueOrNull, ScheduledRun(second, .queued, openSlot: first));
      // A cancelled latest slot does not hide the run of an older slot that is not finished.
      await passes(store().finish('Report@10', state: .cancelled, note: 'skipped'));
      expect((await store().lastScheduled('Report')).valueOrNull, ScheduledRun(second, .cancelled, openSlot: first));
      await passes(store().finish('Report@09', state: .done));
      expect((await store().lastScheduled('Report')).valueOrNull, ScheduledRun(second, .cancelled));
    });

    test('a slot that two schedulers enqueue with the same jobId runs one time', () async {
      final slot = DateTime.utc(2026, 12, 8, 10);
      await enqueue(job('Report@10', name: 'Report', scheduledFor: slot));
      await enqueue(job('Report@10', name: 'Report', scheduledFor: slot));
      expect(await claimIds(), ['Report@10']);
      await passes(store().finish('Report@10', state: .done));
      await enqueue(job('Report@10', name: 'Report', scheduledFor: slot));
      underTest.advance(lease * 2);
      expect(await claimIds(), isEmpty, reason: 'a finished slot is not added again');
    });
  });
}

/// A [FakeJobStore] with an [MkClock], for [runJobStoreConformance].
final class FakeJobStoreUnderTest implements JobStoreUnderTest {
  /// Makes a new, empty store.
  FakeJobStoreUnderTest() : this._(MkClock(DateTime.utc(2026, 12, 8, 10)));

  FakeJobStoreUnderTest._(this._clock) : store = FakeJobStore(now: _clock.now);

  final MkClock _clock;

  @override
  final FakeJobStore store;

  @override
  DateTime get now => _clock.now();

  @override
  void advance(Duration duration) => _clock.advance(duration);

  @override
  Future<void> close() async {}
}
