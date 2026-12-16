/// The conformance suite of the job stores.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart';
import 'package:test_api/scaffolding.dart' show test;

import 'fake_job_store.dart';
import 'mk_clock.dart';
import 'store_conformance_group.dart';

part 'job_suite.dart';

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
/// - A `dedupeKey` stops a second job with the same name while the first job is queued or claimed, also after a
///   retry. After the first job is done or dead, the key is free (D154).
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
void runJobStoreConformance(String name, Future<JobStoreUnderTest> Function() build) => storeConformanceGroup(
  '$name job store conformance',
  build,
  close: (underTest) => underTest.close(),
  tests: (current) {
    final suite = _JobSuite(current);
    _claimTests(suite);
    _finishTests(suite);
    _scheduleTests(suite);
  },
);

/// The tests of the claims: the fields, the duplicates, the sequence and the leases.
void _claimTests(_JobSuite suite) {
  test(
    'a claim gives the job with each field, the input as Data, and the attempt 1',
    () => suite.claimGivesEachField(),
  );
  test('a second job with the same jobId is not added', () => suite.sameJobIdIsNotAdded());
  test(
    'a dedupeKey stops a second job with the same name while the first job is queued or claimed',
    () => suite.dedupeKeyStopsSecondJob(),
  );
  test(
    'a dedupeKey stops a new job after a retry, and is free after the job is done or dead',
    () => suite.dedupeKeyFreesWhenJobEnds(),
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
