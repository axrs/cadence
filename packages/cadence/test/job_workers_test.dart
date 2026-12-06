import 'dart:async';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

Object? _same(String value) => value;

const _input = Contract<String>(name: 'IncomingText', schema: TextRule(), toData: _same);

/// The jobs that ran, by their input.
final ran = <String>[];

/// If not `null`, a job with the input `wait` waits for this completer.
Completer<void>? gate;

final class TextHandler extends JobHandler<String> {
  const TextHandler();

  @override
  Future<Checked<JobOutcome>> run(String job, JobContext ctx) async {
    if (job == 'wait') await gate!.future;
    ran.add(job);
    return const Pass(JobOutcome.done());
  }
}

final class SlotHandler extends JobHandler<DateTime> {
  const SlotHandler();

  @override
  Future<Checked<JobOutcome>> run(DateTime job, JobContext ctx) async {
    ran.add('slot ${job.toIso8601String()}');
    return const Pass(JobOutcome.done());
  }
}

JobHandler<String> _text(String _) => const TextHandler();
JobHandler<DateTime> _slot(String _) => const SlotHandler();

const standard = Job<String, String>(name: 'Standard', incoming: _input, create: _text);
const email = Job<String, String>(name: 'Email', incoming: _input, create: _text, queue: JobQueue('emails'));
const minutely = ScheduledJob<String>(name: 'Minutely', schedule: Schedule.every(Duration(minutes: 1)), create: _slot);

/// Waits until [done] is `true`, for two seconds at most.
Future<void> until(bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue);
}

void main() {
  late FakeJobStore store;
  late MkClock clock;

  setUp(() {
    ran.clear();
    gate = null;
    clock = MkClock(DateTime.utc(2026, 12, 8, 10));
    store = FakeJobStore(now: clock.now);
  });

  Checked<App<String, String>> build(List<Job<Object?, String>> jobs, {bool relay = false}) => App.build(
    routes: const [],
    root: 'deps',
    work: FakeUnitOfWork<String>(),
    effects: EffectHandling(outbox: (_) => FakeOutboxStore(), relay: relay ? const RelayJobOptions() : null),
    jobs: Jobs(
      registry: JobRegistry(jobs, queues: {const JobQueue('emails'): const QueueOptions(concurrency: 2)}),
      store: (_) => store,
    ),
  );

  JobWorkers<String, String> workersOf(
    List<Job<Object?, String>> jobs, {
    void Function(String, Issues)? onFail,
    JobStore? other,
  }) {
    final app = build(jobs).valueOrNull!;
    final runner = JobRunner<String, String>(
      root: 'deps',
      jobs: app.jobRegistry,
      effects: app.effectRegistry,
      work: FakeUnitOfWork<String>(),
      outbox: (_) => FakeOutboxStore(),
      unbound: app.unbound,
      store: (_) => other ?? store,
      clock: clock,
    );
    return JobWorkers(
      runner,
      idle: const Duration(milliseconds: 5),
      maxSleep: const Duration(milliseconds: 5),
      onFail: onFail,
    );
  }

  Future<void> enqueue(String id, String name, {String queue = 'standard'}) => store.enqueue(
    QueuedJob(jobId: JobId(id), name: name, input: id, enqueuedAt: clock.now(), dueAt: clock.now(), queue: queue),
  );

  test('the workers have each queue with its concurrency', () {
    final workers = workersOf([standard, email]);
    expect(workers.queues, {JobQueue.standard: 1, const JobQueue('emails'): 2});
    expect(workers.schedules, isFalse);
    expect('$workers', 'JobWorkers(standard (1), emails (2))');
  });

  test('the workers start one time', () async {
    final workers = workersOf([standard, email]);
    expect(workers.start(), isTrue);
    expect(workers.start(), isFalse);
    expect(workers.running, isTrue);
    await workers.stop();
  });

  test('the workers run the jobs of each queue, and stop', () async {
    final workers = workersOf([standard, email]);
    await enqueue('a', 'Standard');
    await enqueue('b', 'Email', queue: 'emails');
    await enqueue('c', 'Email', queue: 'emails');
    workers.start();
    await until(() => ran.length == 3);
    expect(ran, unorderedEquals(['a', 'b', 'c']));
    expect(await workers.stop(), isTrue);
    expect((workers.running, workers.ran), (false, 3));
    expect(store.jobs.values.map((job) => job.state), everyElement(JobState.done));
  });

  test('the scheduler enqueues the due slots, and a worker runs them', () async {
    final workers = workersOf([minutely])..start();
    expect(workers.schedules, isTrue);
    await until(() => ran.isNotEmpty);
    expect(ran, ['slot 2026-12-08T10:00:00.000Z']);
    clock.advance(const Duration(minutes: 1));
    await until(() => ran.length == 2);
    expect(ran.last, 'slot 2026-12-08T10:01:00.000Z');
    expect(await workers.stop(), isTrue);
  });

  test('stop waits for an attempt that started, to the limit', () async {
    gate = Completer<void>();
    final workers = workersOf([standard])..start();
    await enqueue('wait', 'Standard');
    await until(() => store.jobs['wait']!.state == .claimed);
    expect(await workers.stop(timeout: const Duration(milliseconds: 20)), isFalse);
    gate!.complete();
    expect(await workers.stop(), isTrue);
    expect(ran, ['wait']);
  });

  test('a failed claim goes to onFail, and the worker tries again', () async {
    final failures = <String>[];
    final failing = FakeJobStore(now: clock.now);
    await failing.enqueue(
      QueuedJob(jobId: const JobId('a'), name: 'Standard', input: 'a', enqueuedAt: clock.now(), dueAt: clock.now()),
    );
    failing.failNext(Issues.single(const Unavailable()));
    final workers = workersOf(
      [standard],
      other: failing,
      onFail: (where, issues) => failures.add('$where ${issues.single.code}'),
    )..start();
    await until(() => ran.isNotEmpty);
    expect(failures, ['claim standard cadence.unavailable']);
    await workers.stop();
  });

  test('a runner that throws goes to onFail, and the worker continues', () async {
    final failures = <String>[];
    final throwing = _ThrowingJobStore();
    final workers = workersOf(
      [standard],
      other: throwing,
      onFail: (where, issues) => failures.add('$where ${issues.single.kind.runtimeType}'),
    )..start();
    await until(() => throwing.claims >= 3);
    expect(failures.first, 'claim standard Unexpected');
    expect(workers.running, isTrue);
    await workers.stop();
  });
}

/// A job store whose first claim throws. Each later claim gives no job.
final class _ThrowingJobStore implements JobStore {
  var claims = 0;

  @override
  Future<Checked<List<ClaimedJob>>> claim({required String queue, required int limit, required Duration lease}) async {
    if (claims++ == 0) throw StateError('the store is broken');
    return const Pass([]);
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
