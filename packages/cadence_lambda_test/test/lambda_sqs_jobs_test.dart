import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:cadence_lambda_test/cadence_lambda_test.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

Object? _same(String value) => value;

const _command = Contract<String>(name: 'IncomingCommand', schema: TextRule(minLength: 1), toData: _same);

/// Each attempt writes its input to this log.
final ran = <String>[];

/// Does what its input says: `ok`, `later`, `flaky` (a retryable failure), `bad` (not retryable) or `slow`.
final class _Command extends JobHandler<String> {
  const _Command(String _);

  @override
  Future<Checked<JobOutcome>> run(String job, JobContext ctx) async {
    ran.add('$job #${ctx.attempt}');
    return switch (job) {
      'later' => const Pass(JobOutcome.retryLater(after: Duration(minutes: 1))),
      'flaky' => Fail(Issues.single(const UpstreamFailed('search'))),
      'bad' => Fail(Issues.single(const NotFound('product', id: 'p-1'))),
      'slow' => Future<void>.delayed(const Duration(milliseconds: 300)).then((_) => const Pass(JobOutcome.done())),
      _ => const Pass(JobOutcome.done()),
    };
  }
}

const _reindex = Job<String, String>(
  name: 'Reindex',
  incoming: _command,
  create: _Command.new,
  retry: RetryPolicy(
    maxAttempts: 3,
    backoff: Backoff.exponential(first: Duration(seconds: 1), max: Duration(minutes: 1), jitter: false),
  ),
);

App<String, String> jobsApp() => App.build<String, String>(
  routes: const [],
  root: 'deps',
  work: FakeUnitOfWork<String>(),
  effects: EffectHandling(outbox: (_) => FakeOutboxStore()),
  jobs: Jobs(registry: JobRegistry([_reindex]), store: (_) => FakeJobStore()),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
).valueOrNull!;

QueuedJob job(String input, {String name = 'Reindex'}) => QueuedJob(
  jobId: JobId('job_$input'),
  name: name,
  input: input,
  enqueuedAt: DateTime.utc(2026, 12, 9),
  dueAt: DateTime.utc(2026, 12, 9),
  requestId: const RequestId('req_1'),
  scheduledFor: DateTime.utc(2026, 12, 9, 3),
);

List<Object?> failedIds(Map<String, Object?> response) => [
  for (final item in response['batchItemFailures']! as List<Object?>) (item! as Map)['itemIdentifier'],
];

void main() {
  setUp(ran.clear);

  test('SqsJobMessage gives back the job that it encoded', () {
    final back = (SqsJobMessage.decode(SqsJobMessage.encode(job('ok')).valueOrNull!) as Pass<QueuedJob>).value;
    expect((back.jobId, back.input, back.requestId), ('job_ok', 'ok', 'req_1'));
    expect(back.scheduledFor, DateTime.utc(2026, 12, 9, 3));
  });

  test('SqsJobMessage writes a timestamp, bytes and a decimal of the input as text', () {
    final values = QueuedJob(
      jobId: const JobId('job_values'),
      name: 'Reindex',
      input: {
        'soldAt': DataTimestamp(DateTime.utc(2026, 12, 13, 9, 30)),
        'receipt': DataBytes([1, 2, 3]),
        'price': DataDecimal(BigInt.from(1999), 2),
      },
      enqueuedAt: DateTime.utc(2026, 12, 9),
      dueAt: DateTime.utc(2026, 12, 9),
    );
    final back = SqsJobMessage.decode(SqsJobMessage.encode(values).valueOrNull!).valueOrNull!;
    expect(back.input, {'soldAt': '2026-12-13T09:30:00.000Z', 'receipt': 'AQID', 'price': '19.99'});
  });

  test('SqsJobMessage gives a Fail for an input that JSON cannot write, and does not throw', () {
    final unwritable = QueuedJob(
      jobId: const JobId('job_bad'),
      name: 'Reindex',
      input: {'ratio': double.infinity},
      enqueuedAt: DateTime.utc(2026, 12, 9),
      dueAt: DateTime.utc(2026, 12, 9),
    );
    expect(SqsJobMessage.encode(unwritable), isA<Fail<String>>());
  });

  for (final (name, text) in [('a text that is not JSON', 'not json'), ('a job with no name', '{"jobId": "j"}')]) {
    test('SqsJobMessage gives a Fail for $name', () {
      expect(SqsJobMessage.decode(text), isA<Fail<QueuedJob>>());
    });
  }

  group('answerSqsBatch', () {
    late JobRunner<String, String> runner;
    setUp(() => runner = JobRunner.of(jobsApp()));

    test('reports only the messages that must come again', () async {
      final response = await answerSqsBatch(
        runner,
        MkEvents.sqs([job('ok'), job('later'), job('flaky'), job('ok', name: 'Unknown')]),
      );
      expect(ran, ['ok #1', 'later #1', 'flaky #1']);
      // An unknown job name is not retryable, so it is dead. With no dead letter, SQS redrives it.
      expect(failedIds(response), ['msg-2', 'msg-3', 'msg-4']);
    });

    test('the receive count is the attempt, so the last attempt of a retryable failure is dead', () async {
      final kept = <String>[];
      Future<Checked<void>> keep(QueuedJob job, Issues issues) async {
        kept.add('${job.jobId} ${issues.single.code}');
        return Checked.ok;
      }

      final second = await answerSqsBatch(runner, MkEvents.sqs([job('flaky')], receiveCount: 2), deadLetter: keep);
      expect(failedIds(second), ['msg-1']);
      final last = await answerSqsBatch(runner, MkEvents.sqs([job('flaky')], receiveCount: 3), deadLetter: keep);
      expect(failedIds(last), isEmpty, reason: 'the dead letter keeps it, so SQS deletes the message');
      expect(kept, ['job_flaky cadence.upstream_failed']);
      expect(ran, ['flaky #2', 'flaky #3']);
    });

    test('a failure that is not retryable is dead at once, and a dead letter that fails keeps the message', () async {
      final kept = await answerSqsBatch(
        runner,
        MkEvents.sqs([job('bad')]),
        deadLetter: (job, issues) async => Checked.ok,
      );
      expect(failedIds(kept), isEmpty);
      final refused = await answerSqsBatch(
        runner,
        MkEvents.sqs([job('bad')]),
        deadLetter: (job, issues) async => throw StateError('no queue'),
      );
      expect(failedIds(refused), ['msg-1']);
    });

    test('a body that is not a job is reported', () async {
      final response = await answerSqsBatch(
        runner,
        MkEvents.sqsMessages(['nope', SqsJobMessage.encode(job('ok')).valueOrNull!]),
      );
      expect(failedIds(response), ['msg-1']);
      expect(ran, ['ok #1']);
    });

    test('near the deadline, the next job does not start, and its message is reported', () async {
      final response = await answerSqsBatch(
        runner,
        MkEvents.sqs([job('slow'), job('ok')]),
        deadline: DateTime.now().toUtc().add(const Duration(milliseconds: 500)),
      );
      expect(ran, ['slow #1']);
      expect(failedIds(response), ['msg-2']);
    });
  });

  group('serveJobs', () {
    test('answers each SQS batch, and an event that is not a batch goes to /invocation/error', () async {
      final api = MkRuntimeApi()
        ..enqueue(MkEvents.sqs([job('ok'), job('flaky')]))
        ..enqueue({'version': '2.0'});
      await LambdaRuntime(api).serveJobs(init: () => Pass(jobsApp()));
      expect((api.takeResponse() as Pass<Map<String, Object?>>).value, {
        'batchItemFailures': [
          {'itemIdentifier': 'msg-2'},
        ],
      });
      expect((api.takeError() as Pass<LambdaError>).value.message, contains('not an SQS batch'));
    });

    test('an app with no jobs goes to /init/error', () async {
      final api = MkRuntimeApi()..enqueue(MkEvents.sqs([job('ok')]));
      final app = App.build<String, String>(
        routes: const [],
        root: 'deps',
        work: const UnitOfWork.none(reason: 'a test'),
      ).valueOrNull!;
      expect(await LambdaRuntime(api).serveJobs(init: () => Pass(app)), isA<Fail<void>>());
      expect((api.takeInitError() as Pass<LambdaError>).value.message, contains('serveJobs needs an app with jobs'));
    });
  });
}
