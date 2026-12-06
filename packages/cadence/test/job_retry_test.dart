import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/memory_job_store.dart';

Object? _same(String value) => value;

const command = Contract<String>(name: 'IncomingCommand', schema: TextRule(minLength: 1), toData: _same);

/// Does what its input says.
final class CommandHandler extends JobHandler<String> {
  const CommandHandler();

  @override
  Future<Checked<JobOutcome>> run(String job, JobContext ctx) async => switch (job) {
    'upstream' => Fail(Issues.single(const UpstreamTimedOut('search'))),
    'missing' => Fail(Issues.single(const NotFound('file', id: 'f_1'))),
    'throw' => throw StateError('broken'),
    'later' => const Pass(JobOutcome.retryLater(after: Duration(minutes: 1), reason: 'next page')),
    'cancel' => const Pass(JobOutcome.cancelled(reason: 'file deleted')),
    'tick' => _tick(ctx),
    _ => Pass(JobOutcome.done(note: 'attempt ${ctx.attempt}')),
  };
}

/// The `tick` job calls this, for example to move the clock.
void Function() onTick = () {};

Checked<JobOutcome> _tick(JobContext ctx) {
  onTick();
  return Pass(JobOutcome.done(note: 'attempt ${ctx.attempt}'));
}

JobHandler<String> _create(String _) => const CommandHandler();

const reindex = Job<String, String>(
  name: 'Reindex',
  incoming: command,
  create: _create,
  retry: RetryPolicy(
    maxAttempts: 3,
    backoff: Backoff.exponential(first: Duration(seconds: 10), max: Duration(minutes: 1), jitter: false),
  ),
  timeout: Duration(minutes: 2),
);

const email = Job<String, String>(name: 'Email', incoming: command, create: _create, queue: JobQueue('emails'));

void main() {
  late MkClock clock;
  late FakeUnitOfWork<String> work;
  late MemoryJobStore store;
  late App<String, String> app;
  late JobRunner<String, String> runner;

  setUp(() {
    clock = MkClock(DateTime.utc(2026, 12, 8, 10));
    work = FakeUnitOfWork<String>();
    store = MemoryJobStore(now: clock.now);
    app = App.build<String, String>(
      routes: const [],
      root: 'deps',
      work: work,
      effects: EffectHandling(outbox: (_) => FakeOutboxStore()),
      jobs: Jobs(
        registry: JobRegistry([reindex, email], queues: {const JobQueue('emails'): const QueueOptions()}),
        store: (_) => store,
      ),
    ).valueOrNull!;
    runner = JobRunner.of(app, clock: clock);
  });

  Future<void> enqueue(
    String input, {
    String id = 'job_1',
    String queue = 'standard',
    Duration delay = .zero,
  }) => store.enqueue(
    QueuedJob(
      jobId: JobId(id),
      name: queue == 'emails' ? 'Email' : 'Reindex',
      input: input,
      enqueuedAt: clock.now(),
      dueAt: clock.now().add(delay),
      queue: queue,
    ),
  );

  Future<JobReport> runOnce({JobQueue queue = .standard}) async => (await runner.runOnce(queue: queue)).valueOrNull!;

  group('with a lease of 3 minutes and jobs of 50 seconds', () {
    // The timeout of a job is 2 minutes, and the lease is 3 minutes. After j1, 50 seconds are gone, so j2 can run to
    // its timeout in the lease. After j2, 100 seconds are gone, so j3 cannot.
    late JobRunner<String, String> leased;
    setUp(() async {
      await enqueue('tick', id: 'j1');
      await enqueue('tick', id: 'j2');
      await enqueue('tick', id: 'j3');
      onTick = () => clock.advance(const Duration(seconds: 50));
      addTearDown(() => onTick = () {});
      leased = JobRunner.of(app, clock: clock, lease: const Duration(minutes: 3));
    });

    List<String> ran(JobReport report) => report.results.map((result) => result.attempt.job.jobId.value).toList();

    test('runOnce does not start a job whose timeout ends after the lease of its claim', () async {
      expect(ran((await leased.runOnce()).valueOrNull!), ['j1', 'j2']);
    });

    test('the claim holds the last job until its lease ends, and then the job runs one time', () async {
      await leased.runOnce();
      clock.advance(const Duration(minutes: 2));
      expect(ran((await leased.runOnce()).valueOrNull!), ['j3']);
    });
  });

  test('a done job is finished in the work of its attempt', () async {
    await enqueue('ok');
    final report = await runOnce();
    expect(report.claimed, 1);
    final result = report.results.single;
    expect((result.decision.next, result.decision.note), (JobNext.done, 'attempt 1'));
    expect(result.recorded.isPass, isTrue);
  });

  test('a done job is in the state done, with one work for the claim and one for the attempt', () async {
    await enqueue('ok');
    await runOnce();
    expect(store.jobs['job_1']!.state, JobState.done);
    expect(work.log, ['begin#1', 'commit#1', 'begin#2', 'commit#2']);
    expect(store.log, ['enqueue job_1', 'claim 1', 'finish job_1 done']);
  });

  group('a retryable failure', () {
    setUp(() => enqueue('upstream'));

    test('rolls back the attempt, and retries after 10 seconds', () async {
      final first = (await runOnce()).results.single;
      expect((first.decision.next, first.decision.at), (JobNext.retried, DateTime.utc(2026, 12, 8, 10, 0, 10)));
      expect(work.log.sublist(2), ['begin#2', 'rollback#2', 'begin#3', 'commit#3']);
    });

    test('is not due before the backoff ends', () async {
      await runOnce();
      expect((await runOnce()).claimed, 0);
    });

    test('backs off for 20 seconds after the second attempt', () async {
      await runOnce();
      clock.advance(const Duration(seconds: 10));
      final second = (await runOnce()).results.single;
      expect((second.attempt.attempt, second.decision.next), (2, JobNext.retried));
      expect(second.decision.at, clock.now().add(const Duration(seconds: 20)));
    });

    test('becomes a dead letter when the attempts run out', () async {
      await runOnce();
      clock.advance(const Duration(seconds: 10));
      await runOnce();
      clock.advance(const Duration(seconds: 20));
      final third = (await runOnce()).results.single;
      expect((third.attempt.attempt, third.decision.next), (3, JobNext.dead));
      final dead = store.jobs['job_1']!;
      expect((dead.state, dead.issues!.single.code), (JobState.dead, 'cadence.upstream_timeout'));
    });
  });

  test('a failure that is not retryable is a dead letter at once', () async {
    await enqueue('missing');
    final result = (await runOnce()).results.single;
    expect(result.decision.next, JobNext.dead);
    expect(store.jobs['job_1']!.state, JobState.dead);
  });

  test('a throw is retryable', () async {
    await enqueue('throw');
    expect((await runOnce()).results.single.decision.next, JobNext.retried);
  });

  test('retryLater requeues the job, and the attempt does not count', () async {
    await enqueue('later');
    final first = (await runOnce()).results.single;
    expect((first.decision.next, first.decision.note), (JobNext.requeued, 'next page'));
    expect(store.log.last, 'requeue job_1 free');
    clock.advance(const Duration(minutes: 1));
    expect((await runOnce()).results.single.attempt.attempt, 1);
  });

  test('cancelled finishes the job as cancelled', () async {
    await enqueue('cancel');
    final result = (await runOnce()).results.single;
    expect((result.decision.next, result.decision.note), (JobNext.cancelled, 'file deleted'));
    expect(store.jobs['job_1']!.state, JobState.cancelled);
  });

  test('a job is claimed only from its own queue, and only when it is due', () async {
    await enqueue('ok', id: 'job_e', queue: 'emails');
    await enqueue('ok', id: 'job_later', delay: const Duration(minutes: 5));
    expect((await runOnce()).claimed, 0);
    expect((await runOnce(queue: const JobQueue('emails'))).results.single.attempt.job.jobId, 'job_e');
  });

  test('a failed record rolls back the attempt, and the result tells it', () async {
    final orphan = QueuedJob(
      jobId: const JobId('job_x'),
      name: 'Reindex',
      input: 'ok',
      enqueuedAt: clock.now(),
      dueAt: clock.now(),
    );
    final result = await runner.run(ClaimedJob(orphan, attempt: 1));
    expect(result.attempt.issues!.single.code, 'cadence.not_found');
    expect(result.decision.next, JobNext.dead);
    expect(result.recorded.issuesOrNull!.single.code, 'cadence.not_found');
    expect(work.log, ['begin#1', 'rollback#1', 'begin#2', 'rollback#2']);
  });

  test('the default lease is the longest timeout and one minute', () {
    expect(runner.lease, const Duration(minutes: 3));
  });

  test('a lease that the app gives replaces the default', () {
    expect(JobRunner.of(app, lease: const Duration(seconds: 5)).lease, const Duration(seconds: 5));
  });

  test('a runner with no store cannot claim or run', () async {
    final bare = JobRunner<String, String>(
      root: 'deps',
      jobs: app.jobRegistry,
      effects: app.effectRegistry,
      work: work,
    );
    expect((await bare.runOnce()).issuesOrNull!.single.at.pointer, '/store');
    final orphan = QueuedJob(
      jobId: const JobId('j'),
      name: 'Reindex',
      input: 'ok',
      enqueuedAt: clock.now(),
      dueAt: clock.now(),
    );
    final result = await bare.run(ClaimedJob(orphan, attempt: 1));
    expect(result.decision.next, JobNext.dead);
  });

  for (final (name, kind, retryable) in [
    ('UpstreamFailed', const UpstreamFailed('x'), true),
    ('Unavailable', const Unavailable(), true),
    ('DeadlineExceeded', const DeadlineExceeded(), true),
    ('a concurrent update', const Conflict(reason: 'concurrent_update'), true),
    ('Unexpected', Unexpected(StateError('x')), true),
    ('another Conflict', const Conflict(), false),
    ('NotFound', const NotFound('file', id: 'f'), false),
  ]) {
    test('$name is ${retryable ? '' : 'not '}retryable', () {
      expect(JobRunner.isRetryable(Issues.single(kind)), retryable);
    });
  }

  test('a retryable issue with an issue that is not retryable is not retryable', () {
    expect(
      JobRunner.isRetryable(
        Issues.of(Issue(const Unavailable()), rest: [Issue(const ContractViolation('X', direction: .effect))]),
      ),
      isFalse,
    );
  });

  test('the report finds the results by their decision', () async {
    await enqueue('ok', id: 'a');
    await enqueue('missing', id: 'b');
    final report = await runOnce();
    expect(report.withNext(.dead).single.attempt.job.jobId, 'b');
    expect('$report', 'JobReport(2 jobs)');
    expect('${report.results.first}', 'JobResult(Reindex, done)');
  });
}
