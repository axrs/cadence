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
/// - A claim holds a job for its lease. After the lease, another claim gets the job with the next attempt.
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

    final suite = _JobSuite(() => underTest);
    _claimTests(suite);
    _finishTests(suite);
    _scheduleTests(suite);
  });
}

/// The tests of the claims: the fields, the duplicates, the sequence and the leases.
void _claimTests(_JobSuite suite) {
  test(
    'a claim gives the job with each field, the input as Data, and the attempt 1',
    () => suite.claimGivesEachField(),
  );
  test('a second job with the same jobId is not added', () => suite.sameJobIdIsNotAdded());
  test(
    'a dedupeKey stops a second job with the same name while the first job is queued',
    () => suite.dedupeKeyStopsSecondJob(),
  );
  test(
    'a claim gives the due jobs of one queue, in the sequence of their due time, to the limit',
    () => suite.claimGivesDueJobsInSequence(),
  );
  test('after the lease, another claim gets the job with the next attempt', () => suite.leaseEndGivesNextAttempt());
}

/// The tests of `finish`, `requeue` and `dead`.
void _finishTests(_JobSuite suite) {
  test('a finished job is not claimed again', () => suite.finishedJobIsNotClaimed());
  test('requeue makes the job due at the time, with its issues and the next attempt', () => suite.requeueMakesJobDue());
  test('requeue with countsAttempt false keeps the number of the attempt', () => suite.requeueKeepsAttempt());
  test('a dead job is not claimed again', () => suite.deadJobIsNotClaimed());
  test('a worker whose lease went to another worker cannot change the job', () => suite.lostLeaseCannotChangeJob());
  test(
    'finish with the attempt 0 changes only a job that is queued and has no attempts',
    () => suite.finishWithAttemptZero(),
  );
  test('finish, requeue and dead give NotFound for a job that is not there', () => suite.missingJobGivesNotFound());
}

/// The tests of the scheduled slots.
void _scheduleTests(_JobSuite suite) {
  test(
    'lastScheduled gives the latest slot of the name, the state of its run, and the oldest open slot',
    () => suite.lastScheduledGivesLatestSlot(),
  );
  test('a slot that two schedulers enqueue with the same jobId runs one time', () => suite.slotRunsOneTime());
}

/// The lease of each claim in the suite.
const _lease = Duration(minutes: 1);

/// The steps and the tests of [runJobStoreConformance]. Each test gets the store of the current test.
final class _JobSuite {
  _JobSuite(this._underTest);

  final JobStoreUnderTest Function() _underTest;

  /// The store and its clock of the current test.
  JobStoreUnderTest get underTest => _underTest();

  /// The store of the current test.
  JobStore get store => underTest.store;

  /// Gives a job with the [id], due after [due].
  QueuedJob job(
    String id, {
    String name = 'SendEmail',
    Duration due = .zero,
    String queue = 'standard',
    String? dedupeKey,
    DateTime? scheduledFor,
  }) => .new(
    jobId: JobId(id),
    name: name,
    input: {'to': 'ada@example.com', 'id': id},
    enqueuedAt: underTest.now,
    dueAt: underTest.now.add(due),
    queue: queue,
    dedupeKey: dedupeKey,
    scheduledFor: scheduledFor,
  );

  /// Adds the [job], and expects a `Pass`.
  Future<void> enqueue(QueuedJob job) async => expect(await store.enqueue(job), isA<Pass<void>>());

  /// Claims the due jobs of the [queue], to the [limit].
  Future<List<ClaimedJob>> claim({String queue = 'standard', int limit = 10}) async =>
      switch (await store.claim(queue: queue, limit: limit, lease: _lease)) {
        Pass(:final value) => value,
        Fail(:final issues) => fail('claim failed: $issues'),
      };

  /// Claims the due jobs of the [queue], to the [limit], and gives their ids.
  Future<List<String>> claimIds({String queue = 'standard', int limit = 10}) async => [
    for (final claimed in await claim(queue: queue, limit: limit)) claimed.job.jobId,
  ];

  /// Expects a `Pass` from the [call].
  Future<void> passes(Future<Checked<void>> call) async => expect(await call, isA<Pass<void>>());

  /// Claims one job, and fails the test if the claim gives another number of jobs.
  Future<ClaimedJob> claimOne({String by = 'a worker'}) async => switch (await claim()) {
    [final only] => only,
    final other => fail('$by expected one claimed job, got $other'),
  };

  /// Gives the kinds of the issues of the [result].
  List<IssueKind> kindsOf(Checked<void> result) => [...?result.issuesOrNull?.map((issue) => issue.kind)];

  /// The test: a claim gives the job with each field, the input as Data, and the attempt 1.
  Future<void> claimGivesEachField() async {
    final queued = _fullJob();
    await enqueue(queued);
    final claimed = (await claim()).single;
    expect(claimed.attempt, 1);
    expect(claimed.issues, isNull);
    _expectSameJob(claimed.job, queued);
  }

  /// Gives a job with a value in each field, and an input with each kind of `Data`.
  QueuedJob _fullJob() => QueuedJob(
    jobId: const JobId('job_1'),
    name: 'SendEmail',
    input: {
      'to': 'ada@example.com',
      'lines': [1, 2.5, true, null, 'text'],
      'nested': {'a': 'b'},
    },
    enqueuedAt: underTest.now,
    dueAt: underTest.now,
    dedupeKey: 'ada',
    requestId: const RequestId('req_1'),
    traceId: 'trace_1',
    traceparent: '00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01',
    scheduledFor: DateTime.utc(2026, 12, 8, 10),
  );

  /// Expects that the claimed job [got] has each field of the [queued] job.
  void _expectSameJob(QueuedJob got, QueuedJob queued) {
    expect(Data.equals(got.input, queued.input), isTrue, reason: 'the input is ${Data.debug(got.input)}');
    expect(
      (got.jobId, got.name, got.queue, got.dedupeKey, got.requestId, got.traceId),
      ('job_1', 'SendEmail', 'standard', 'ada', 'req_1', 'trace_1'),
    );
    expect(got.traceparent, queued.traceparent);
    expect(
      (got.enqueuedAt.isAtSameMomentAs(queued.enqueuedAt), got.dueAt.isAtSameMomentAs(queued.dueAt)),
      (true, true),
    );
    expect(got.scheduledFor?.isAtSameMomentAs(queued.scheduledFor!), isTrue);
  }

  /// The test: a second job with the same jobId is not added.
  Future<void> sameJobIdIsNotAdded() async {
    await enqueue(job('job_1'));
    await enqueue(job('job_1', due: const Duration(minutes: 5)));
    expect(await claimIds(), ['job_1']);
    expect(await claimIds(), isEmpty);
  }

  /// The test: a dedupeKey stops a second job with the same name while the first job is queued.
  Future<void> dedupeKeyStopsSecondJob() async {
    await enqueue(job('job_1', dedupeKey: 'ada'));
    await enqueue(job('job_2', dedupeKey: 'ada'));
    await enqueue(job('job_3', name: 'SendSms', dedupeKey: 'ada'));
    expect(await claimIds(), unorderedEquals(['job_1', 'job_3']));
    await enqueue(job('job_4', dedupeKey: 'ada'));
    expect(await claimIds(), ['job_4'], reason: 'the first job is claimed, so it does not wait in the queue');
  }

  /// The test: a claim gives the due jobs of one queue, in the sequence of their due time, to the limit.
  Future<void> claimGivesDueJobsInSequence() async {
    await enqueue(job('later', due: const Duration(seconds: 30)));
    await enqueue(job('now'));
    await enqueue(job('earlier', due: const Duration(seconds: -30)));
    await enqueue(job('future', due: const Duration(hours: 1)));
    await enqueue(job('email', queue: 'emails'));
    expect(await claimIds(), ['earlier', 'now']);
    underTest.advance(_lease + const Duration(seconds: 1));
    expect(await claimIds(limit: 2), ['earlier', 'now'], reason: 'the leases ended');
    expect(await claimIds(limit: 2), ['later']);
    expect(await claimIds(queue: 'emails'), ['email']);
  }

  /// The test: after the lease, another claim gets the job with the next attempt.
  Future<void> leaseEndGivesNextAttempt() async {
    await enqueue(job('job_1'));
    expect((await claim()).single.attempt, 1);
    underTest.advance(const Duration(seconds: 30));
    expect(await claim(), isEmpty);
    underTest.advance(_lease);
    expect((await claim()).single.attempt, 2);
  }

  /// The test: a finished job is not claimed again.
  Future<void> finishedJobIsNotClaimed() async {
    await enqueue(job('done'));
    await enqueue(job('cancelled'));
    await claim();
    await passes(store.finish(const JobId('done'), state: .done));
    await passes(store.finish(const JobId('cancelled'), state: .cancelled, note: 'the order is closed'));
    underTest.advance(_lease * 2);
    expect(await claim(), isEmpty);
  }

  /// The test: requeue makes the job due at the time, with its issues and the next attempt.
  Future<void> requeueMakesJobDue() async {
    await enqueue(job('job_1'));
    await claim();
    final issues = Issues.single(const UpstreamFailed('mail'));
    await passes(
      store.requeue(const JobId('job_1'), at: underTest.now.add(const Duration(seconds: 30)), issues: issues),
    );
    expect(await claim(), isEmpty, reason: 'the job is not due');
    underTest.advance(const Duration(seconds: 30));
    final again = (await claim()).single;
    expect((again.attempt, again.issues?.single.code), (2, 'cadence.upstream_failed'));
  }

  /// The test: requeue with countsAttempt false keeps the number of the attempt.
  Future<void> requeueKeepsAttempt() async {
    await enqueue(job('job_1'));
    await claim();
    await passes(store.requeue(const JobId('job_1'), at: underTest.now, countsAttempt: false));
    expect((await claim()).single.attempt, 1);
  }

  /// The test: a dead job is not claimed again.
  Future<void> deadJobIsNotClaimed() async {
    await enqueue(job('job_1'));
    await claim();
    await passes(store.dead(const JobId('job_1'), issues: Issues.single(const UpstreamFailed('mail'))));
    underTest.advance(_lease * 2);
    expect(await claim(), isEmpty);
  }

  /// The test: a worker whose lease went to another worker cannot change the job.
  Future<void> lostLeaseCannotChangeJob() async {
    await enqueue(job('job_1'));
    final first = await claimOne();
    underTest.advance(_lease * 2);
    // After the lease, another worker claims the job.
    final second = await claimOne(by: 'another worker');
    expect((first.attempt, second.attempt), (1, 2));
    for (final call in _lateCalls(first.attempt)) {
      expect(kindsOf(await call), [JobStore.claimLost]);
    }
    await passes(store.finish(const JobId('job_1'), state: .done, attempt: second.attempt));
    expect(
      kindsOf(await store.finish(const JobId('job_1'), state: .done, attempt: second.attempt)),
      [JobStore.claimLost],
      reason: 'a finished job is not claimed',
    );
    underTest.advance(_lease * 2);
    expect(await claim(), isEmpty, reason: 'the late worker did not change the finished job');
  }

  /// Gives the calls of a worker with the old [attempt] of `job_1`: `finish`, `requeue` and `dead`.
  List<Future<Checked<void>>> _lateCalls(int attempt) {
    final issues = Issues.single(const UpstreamFailed('mail'));
    return [
      store.finish(const JobId('job_1'), state: .done, attempt: attempt),
      store.requeue(const JobId('job_1'), at: underTest.now, issues: issues, attempt: attempt),
      store.dead(const JobId('job_1'), issues: issues, attempt: attempt),
    ];
  }

  /// The test: finish with the attempt 0 changes only a job that is queued and has no attempts.
  Future<void> finishWithAttemptZero() async {
    await enqueue(job('job_1'));
    await enqueue(job('job_2'));
    await passes(store.finish(const JobId('job_1'), state: .cancelled, attempt: 0));
    await claimOne();
    expect(
      kindsOf(await store.finish(const JobId('job_2'), state: .cancelled, attempt: 0)),
      [JobStore.claimLost],
      reason: 'a worker claimed the job',
    );
  }

  /// The test: finish, requeue and dead give NotFound for a job that is not there.
  Future<void> missingJobGivesNotFound() async {
    final calls = [
      store.finish(const JobId('none'), state: .done),
      store.requeue(const JobId('none'), at: underTest.now),
      store.dead(const JobId('none'), issues: Issues.single(const UpstreamFailed('mail'))),
    ];
    for (final call in calls) {
      expect((await call).issuesOrNull?.single.kind, isA<NotFound>());
    }
  }

  /// The test: lastScheduled gives the latest slot of the name, the state of its run, and the oldest open slot.
  Future<void> lastScheduledGivesLatestSlot() async {
    expect((await store.lastScheduled('Report')).valueOrNull, isNull);
    final first = DateTime.utc(2026, 12, 8, 9);
    final second = DateTime.utc(2026, 12, 8, 10);
    await enqueue(job('Report@09', name: 'Report', scheduledFor: first));
    await enqueue(job('Report@10', name: 'Report', scheduledFor: second, due: const Duration(hours: 1)));
    await enqueue(job('Other@11', name: 'Other', scheduledFor: DateTime.utc(2026, 12, 8, 11)));
    await enqueue(job('plain', name: 'Report'));
    expect((await store.lastScheduled('Report')).valueOrNull, ScheduledRun(second, .queued, openSlot: first));
    // A cancelled latest slot does not hide the run of an older slot that is not finished.
    await passes(store.finish(const JobId('Report@10'), state: .cancelled, note: 'skipped'));
    expect((await store.lastScheduled('Report')).valueOrNull, ScheduledRun(second, .cancelled, openSlot: first));
    await passes(store.finish(const JobId('Report@09'), state: .done));
    expect((await store.lastScheduled('Report')).valueOrNull, ScheduledRun(second, .cancelled));
  }

  /// The test: a slot that two schedulers enqueue with the same jobId runs one time.
  Future<void> slotRunsOneTime() async {
    final slot = DateTime.utc(2026, 12, 8, 10);
    await enqueue(job('Report@10', name: 'Report', scheduledFor: slot));
    await enqueue(job('Report@10', name: 'Report', scheduledFor: slot));
    expect(await claimIds(), ['Report@10']);
    await passes(store.finish(const JobId('Report@10'), state: .done));
    await enqueue(job('Report@10', name: 'Report', scheduledFor: slot));
    underTest.advance(_lease * 2);
    expect(await claimIds(), isEmpty, reason: 'a finished slot is not added again');
  }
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
