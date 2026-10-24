/// The jobs of an `MkApp`: run them in a test, step by step, with an `MkClock`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart' show fail;

import 'fake_job_store.dart';
import 'mk_clock.dart';

/// The jobs of an app in a test.
///
/// `MkApp.jobs` gives it. The jobs use a `FakeJobStore` and the `MkClock` of the app, so a test can advance the
/// time through the backoff of a retry.
///
/// ```dart
/// await app.send(MkRequest.put('/staff/me/avatar', …));
/// expect(app.jobs.queued, [isJob(generateThumbnails).having((j) => j.sizes, 'sizes', [128, 512])]);
/// expect(await app.jobs.runQueued(), allJobsDone);
/// ```
final class MkJobs<D> {
  /// Makes the jobs of [app] with the [store] and the [clock].
  MkJobs(this.app, {required this.store, required this.clock});

  /// The app.
  final App<D, D> app;

  /// The job store.
  final FakeJobStore store;

  /// The clock of the runner and the store.
  final MkClock clock;

  var _count = 0;

  /// The runner of the jobs, with the [clock].
  JobRunner<D, D> get runner => JobRunner.of(app, clock: clock);

  /// The jobs that wait in the queue, in the sequence of `enqueue`.
  List<QueuedJob> get queued => store.queued;

  /// Puts [job] with the [input] in the queue, due after [delay]. The id is `job_1`, `job_2` and so on.
  ///
  /// If the contract of the job does not encode the [input], the test fails.
  Future<void> enqueue<I>(Job<I, D> job, I input, {Duration delay = Duration.zero}) async {
    final data = switch (job.incoming.encode(input)) {
      Pass(:final value) => value,
      Fail(:final issues) => fail('MkJobs.enqueue: the input of ${job.name} does not encode: $issues'),
    };
    final now = clock.now();
    final queued = QueuedJob(
      jobId: 'job_${++_count}',
      name: job.name,
      input: data,
      enqueuedAt: now,
      dueAt: now.add(delay),
      queue: job.queue.name,
    );
    if (await store.enqueue(queued) case Fail(:final issues)) fail('MkJobs.enqueue: the store failed: $issues');
  }

  /// Delivers the entries of the outbox, until no entry is due, and gives the number of delivered entries.
  ///
  /// The relay claims an eager entry at once. If the app has no outbox, gives 0.
  Future<int> relay() async {
    final OutboxRelay<D, D> relay;
    switch (OutboxRelay.of(app, eagerGrace: Duration.zero, clock: clock)) {
      case Fail():
        return 0;
      case Pass(:final value):
        relay = value;
    }
    var delivered = 0;
    while (true) {
      final report = switch (await relay.runOnce()) {
        Pass(:final value) => value,
        Fail(:final issues) => fail('MkJobs.relay: the claim failed: $issues'),
      };
      delivered += report.delivered;
      if (report.claimed == 0) return delivered;
    }
  }

  /// Delivers the outbox, then runs one attempt of each job that is due now, in each queue.
  ///
  /// A job that a job enqueues waits for the next call. If a claim fails, the test fails.
  Future<MkJobReport> runQueued() async {
    await relay();
    final results = <JobResult>[];
    final queues = {for (final job in app.jobs.jobs) job.queue};
    for (final queue in queues) {
      switch (await runner.runOnce(queue: queue, limit: 1 << 20)) {
        case Fail(:final issues):
          fail('MkJobs.runQueued: the claim of ${queue.name} failed: $issues');
        case Pass(:final value):
          results.addAll(value.results);
      }
    }
    return MkJobReport(results);
  }

  /// Enqueues the due slots of the scheduled jobs, then does [runQueued].
  Future<MkJobReport> runDue() async {
    if (await runner.schedule() case Fail(:final issues)) fail('MkJobs.runDue: the schedule failed: $issues');
    return runQueued();
  }

  /// Does [runQueued] again and again until no job is open and the outbox has no due entry. Between two rounds,
  /// advances the [clock] to the due time of the next job, for example after the backoff of a retry.
  ///
  /// A job that a job enqueues goes to the outbox. Thus each round also delivers the outbox after the attempts, and
  /// a delivered entry starts the next round. If jobs are still open after [maxRounds], the test fails.
  Future<MkJobReport> runUntilSettled({int maxRounds = 100}) async {
    final results = <JobResult>[];
    for (var round = 0; round < maxRounds; round++) {
      results.addAll((await runQueued()).results);
      if (await relay() > 0) continue;
      final open = store.open;
      if (open.isEmpty) return MkJobReport(results);
      final next = open
          .where((job) => job.state == JobState.queued)
          .map((job) => job.dueAt)
          .fold<DateTime?>(null, (first, due) => first == null || due.isBefore(first) ? due : first);
      if (next != null && next.isAfter(clock.now())) clock.advance(next.difference(clock.now()));
    }
    return fail('MkJobs.runUntilSettled: ${store.open.length} job(s) are still open after $maxRounds rounds.');
  }

  @override
  String toString() => 'MkJobs(${store.jobs.length} jobs)';
}

/// The results of the attempts of an `MkJobs` call.
final class MkJobReport {
  /// Makes the report.
  MkJobReport(List<JobResult> results) : results = List.unmodifiable(results);

  /// The result of each attempt, in sequence.
  final List<JobResult> results;

  /// The number of attempts.
  int get attempts => results.length;

  /// The results of the attempts of [job].
  List<JobResult> ran(Job<Object?, Object?> job) => [
    for (final result in results)
      if (result.attempt.job.name == job.name) result,
  ];

  /// The results with the decision [next].
  List<JobResult> withNext(JobNext next) => [
    for (final result in results)
      if (result.decision.next == next) result,
  ];

  @override
  String toString() =>
      'MkJobReport(${[for (final result in results) '${result.attempt.job.name} ${result.decision.next.name}'].join(', ')})';
}
