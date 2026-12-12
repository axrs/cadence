import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:cadence_lambda_test/cadence_lambda_test.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// Each run writes its slot and its job id to this log.
final ran = <String>[];

/// The behaviour of the next run: `ok`, `flaky` (a retryable failure), `bad` (not retryable) or `later`.
var mode = 'ok';

final class _Cleanup extends JobHandler<DateTime> {
  const _Cleanup(String _);

  @override
  Future<Checked<JobOutcome>> run(DateTime slot, JobContext ctx) async {
    ran.add('${slot.toIso8601String()} ${ctx.jobId}');
    return switch (mode) {
      'flaky' => Fail(Issues.single(const UpstreamFailed('db'))),
      'bad' => Fail(Issues.single(const NotFound('table', id: 't'))),
      'later' => const Pass(JobOutcome.retryLater(after: Duration(minutes: 1))),
      _ => const Pass(JobOutcome.done()),
    };
  }
}

const _cleanup = ScheduledJob<String>(
  name: 'NightlyCleanup',
  schedule: Schedule.cron('0 3 * * *'),
  create: _Cleanup.new,
);

App<String, String> jobsApp() => App.build<String, String>(
  routes: const [],
  root: 'deps',
  work: FakeUnitOfWork<String>(),
  effects: EffectHandling(outbox: (_) => FakeOutboxStore()),
  jobs: Jobs(registry: JobRegistry([_cleanup]), store: (_) => FakeJobStore()),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
).valueOrNull!;

final slot = DateTime.utc(2026, 12, 9, 3);

void main() {
  late JobRunner<String, String> runner;
  setUp(() {
    ran.clear();
    mode = 'ok';
    runner = JobRunner.of(jobsApp());
  });

  test('SchedulerEvent.input is the input of the target, with the context attribute of the time', () {
    expect(SchedulerEvent.input('NightlyCleanup'), {
      'source': 'cadence.scheduler',
      'job': 'NightlyCleanup',
      'scheduledFor': '<aws.scheduler.scheduled-time>',
    });
    expect(MkEvents.scheduler('NightlyCleanup', slot)['scheduledFor'], '2026-12-09T03:00:00Z');
  });

  test('runs the slot with the slot id as the job id', () async {
    final result = await answerSchedulerEvent(runner, MkEvents.scheduler('NightlyCleanup', slot));
    expect((result as Pass<Map<String, Object?>>).value, {
      'jobId': 'NightlyCleanup@2026-12-09T03:00:00.000Z',
      'outcome': 'done',
    });
    expect(ran, ['2026-12-09T03:00:00.000Z NightlyCleanup@2026-12-09T03:00:00.000Z']);
  });

  test('a retryable failure or retryLater gives a Fail, so the slot runs again', () async {
    mode = 'flaky';
    final flaky = await answerSchedulerEvent(runner, MkEvents.scheduler('NightlyCleanup', slot));
    expect((flaky as Fail).issues.single.kind, isA<UpstreamFailed>());
    mode = 'later';
    expect(await answerSchedulerEvent(runner, MkEvents.scheduler('NightlyCleanup', slot)), isA<Fail<Object?>>());
  });

  test('a dead slot goes to the dead letter, or else gives a Fail', () async {
    mode = 'bad';
    expect(await answerSchedulerEvent(runner, MkEvents.scheduler('NightlyCleanup', slot)), isA<Fail<Object?>>());
    final kept = <String>[];
    final result = await answerSchedulerEvent(
      runner,
      MkEvents.scheduler('NightlyCleanup', slot),
      deadLetter: (job, issues) async {
        kept.add(job.jobId);
        return Checked.ok;
      },
    );
    expect((result as Pass<Map<String, Object?>>).value['outcome'], 'dead');
    expect(kept, ['NightlyCleanup@2026-12-09T03:00:00.000Z']);
  });

  test('an unknown job or a bad time gives a Fail, and runs nothing', () async {
    final unknown = await answerSchedulerEvent(runner, MkEvents.scheduler('Nope', slot));
    expect((unknown as Fail).issues.single.kind, isA<NotOneOf>());
    final bad = await answerSchedulerEvent(runner, {...SchedulerEvent.input('NightlyCleanup')});
    expect((bad as Fail).issues.single.kind, isA<Malformed>());
    expect(ran, isEmpty);
  });

  test('serveJobs answers a scheduler event and an SQS batch in the same function', () async {
    final api = MkRuntimeApi()
      ..enqueue(MkEvents.scheduler('NightlyCleanup', slot))
      ..enqueue(MkEvents.sqs([]))
      ..enqueue(MkEvents.scheduler('Nope', slot));
    await LambdaRuntime(api).serveJobs(init: () => Pass(jobsApp()));
    expect((api.takeResponse() as Pass<Map<String, Object?>>).value['outcome'], 'done');
    // An empty batch is not a batch of jobs.
    expect(api.takeError(), isA<Pass<LambdaError>>());
    expect(api.takeError(), isA<Pass<LambdaError>>());
  });
}
