import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/memory_job_store.dart';

Object? _same(String value) => value;

const fileKey = Contract<String>(name: 'IncomingFileKey', schema: TextRule(minLength: 1), toData: _same);

/// Counts the runs, and gives the outcome of the test.
final class CountHandler extends JobHandler<String> {
  CountHandler(this.runs);
  final List<String> runs;

  @override
  Future<Checked<JobOutcome>> run(String job, JobContext ctx) async {
    runs.add('$job#${ctx.attempt}');
    return const Pass(JobOutcome.done());
  }
}

Job<String, List<String>> job(
  String name, {
  JobQueue queue = .standard,
  WorkOptions work = const WorkOptions(scope: .attempt),
  Duration timeout = Job.defaultTimeout,
}) => Job<String, List<String>>(
  name: name,
  incoming: fileKey,
  create: CountHandler.new,
  queue: queue,
  work: work,
  timeout: timeout,
);

/// Builds an app with a work, an outbox and a job store, and the [jobs].
Checked<App<List<String>, List<String>>> build(JobRegistry<List<String>> jobs) => App.build(
  routes: const [],
  root: [],
  work: FakeUnitOfWork<List<String>>(),
  effects: EffectHandling(outbox: (_) => FakeOutboxStore()),
  jobs: Jobs(registry: jobs, store: (_) => MemoryJobStore()),
);

/// Each issue as text: the pointer, the code and the reason.
List<String> lines(Issues issues) => [
  for (final issue in issues) '${issue.at.pointer} ${issue.code} ${(issue.hint! as Because).reason}',
];

void main() {
  group('JobOutcome', () {
    test('has equality', () {
      expect(const JobOutcome.done(), const JobDone());
      expect(const JobOutcome.done(note: 'x'), isNot(const JobOutcome.done()));
      expect(
        const JobOutcome.retryLater(after: Duration(seconds: 5), reason: 'r'),
        const JobRetryLater(after: Duration(seconds: 5), reason: 'r'),
      );
      expect(const JobOutcome.cancelled(reason: 'gone'), const JobCancelled(reason: 'gone'));
      expect(const JobOutcome.cancelled(reason: 'gone').hashCode, const JobCancelled(reason: 'gone').hashCode);
    });

    for (final (outcome, text) in const [
      (JobOutcome.done(), 'JobOutcome.done'),
      (JobOutcome.done(note: 'file deleted'), 'JobOutcome.done(file deleted)'),
      (JobOutcome.retryLater(after: Duration(seconds: 1)), 'JobOutcome.retryLater(0:00:01.000000)'),
      (JobOutcome.cancelled(reason: 'gone'), 'JobOutcome.cancelled(gone)'),
    ]) {
      test('shows $text', () {
        expect('$outcome', text);
      });
    }
  });

  group('JobContext', () {
    test('gives the notes and the progress to the runner', () async {
      final notes = <String, Object?>{};
      final progress = <(double, String?)>[];
      final ctx = JobContext(
        jobId: const JobId('job_1'),
        name: 'GenerateThumbnails',
        attempt: 2,
        enqueuedAt: DateTime.utc(2026, 12, 8),
        deadline: DateTime.utc(2026, 12, 8, 0, 1),
        effects: Effects(),
        onNote: (key, value) => notes[key] = value,
        onProgress: (fraction, message) async => progress.add((fraction, message)),
      );
      ctx.note('sizes', 2);
      await ctx.progress(0.5, message: 'half');
      await ctx.progress(1.5);
      expect(notes, {'sizes': 2});
      expect(progress, [(0.5, 'half'), (1.0, null)]);
      expect('$ctx', 'JobContext(GenerateThumbnails, job_1, attempt 2)');
    });

    test('works with no runner callbacks', () async {
      final ctx = JobContext(
        jobId: const JobId('job_1'),
        name: 'Cleanup',
        attempt: 1,
        enqueuedAt: DateTime.utc(2026),
        deadline: DateTime.utc(2026),
        effects: Effects(),
      );
      ctx.note('a', 1);
      await ctx.progress(0.1);
      expect(ctx.scheduledFor, isNull);
    });
  });

  group('Job', () {
    test('has defaults for the retries, the timeout, the queue and the scope', () {
      final thumbnails = job('GenerateThumbnails');
      expect((thumbnails.retry.attempts, thumbnails.retry.backoff.first), (5, const Duration(seconds: 10)));
      expect(thumbnails.timeout, const Duration(minutes: 1));
      expect((thumbnails.queue, thumbnails.scope), (JobQueue.standard, WorkScope.attempt));
      expect(job('A', work: const WorkOptions()).scope, WorkScope.attempt);
    });

    test('shows its name', () {
      expect('${job('GenerateThumbnails')}', 'Job(GenerateThumbnails)');
    });

    test('creates a handler that runs with the dependencies', () async {
      final runs = <String>[];
      final ctx = JobContext(
        jobId: const JobId('j'),
        name: 'GenerateThumbnails',
        attempt: 1,
        enqueuedAt: DateTime.utc(2026),
        deadline: DateTime.utc(2026),
        effects: Effects(),
      );
      expect(
        await job('GenerateThumbnails').create(runs).run('files/1', ctx),
        const Pass<JobOutcome>(JobOutcome.done()),
      );
      expect(runs, ['files/1#1']);
    });
  });

  group('JobQueue', () {
    test('two queues with the same name are equal', () {
      expect(const JobQueue('emails'), const JobQueue('emails'));
      expect(const JobQueue('standard'), JobQueue.standard);
      expect('${const JobQueue('emails')}', 'JobQueue(emails)');
    });
  });

  group('JobRegistry', () {
    final registry = JobRegistry<List<String>>(
      [job('A'), job('B', queue: const JobQueue('emails'))],
      queues: {const JobQueue('emails'): const QueueOptions(concurrency: 2)},
    );

    test('finds a job by its name', () {
      expect(registry.named('B')?.queue, const JobQueue('emails'));
      expect(registry.named('C'), isNull);
    });

    test('gives the options of a queue, or the default options', () {
      expect(registry.optionsOf(const JobQueue('emails')).concurrency, 2);
      expect(registry.optionsOf(.standard).concurrency, 1);
    });

    test('has no problems for correct jobs, and shows their names', () {
      expect(registry.problems(), isEmpty);
      expect('$registry', 'JobRegistry(A, B)');
    });

    test('none has no jobs', () {
      expect(const JobRegistry<Object?>.none().jobs, isEmpty);
    });

    group('with a problem of each kind', () {
      final registry = JobRegistry<List<String>>(
        [
          job('A'),
          job('A'),
          job(' '),
          job('B', work: const WorkOptions(scope: .request)),
          job('C', queue: const JobQueue('emails')),
          job('D', timeout: .zero),
        ],
        queues: {const JobQueue('slow'): const QueueOptions(concurrency: 0)},
      );

      test('gives every problem', () {
        expect(registry.problems().map((problem) => problem.$1.code), [
          'cadence.duplicate_item',
          'cadence.required',
          'cadence.not_one_of',
          'cadence.not_one_of',
          'cadence.too_small',
          'cadence.too_small',
        ]);
      });

      test('gives the index of the first job with a duplicate name', () {
        expect(registry.problems().first.$1.params, {'index': 0, 'by': 'name'});
      });

      test('gives the allowed queues for an unknown queue', () {
        expect(registry.problems().elementAt(3).$1.params, {
          'allowed': ['standard', 'slow'],
        });
      });
    });
  });

  group('App.build', () {
    test('keeps the jobs of the app, and adds the job of the outbox relay', () {
      final a = job('A');
      final app = build(JobRegistry<List<String>>([a])).valueOrNull!;
      expect(app.jobRegistry.jobs.first, same(a));
      expect(app.jobRegistry.jobs.map((job) => job.name), ['A', 'cadence.outbox_relay']);
      expect(app.jobRegistry.queues.keys, [RelayJobOptions.queue]);
    });

    test('fails for each problem of the jobs, at /settings/jobs', () {
      final result = build(JobRegistry([job('A'), job('A')]));
      expect(lines(result.issuesOrNull!), [
        '/settings/jobs cadence.duplicate_item jobs: two jobs have the name A. The queue finds a job by its name, so '
            'each name must be unique.',
      ]);
    });

    test('fails if the job handlers have no dependencies outside the unit of work', () {
      final result = App.build<String, List<String>>(
        routes: const [],
        root: 'root',
        work: const UnitOfWork.none(reason: 'test'),
        jobs: Jobs(registry: JobRegistry([job('A')])),
      );
      expect(
        lines(result.issuesOrNull!),
        contains(startsWith('/settings/unbound cadence.required unbound: the job handlers need a List<String>')),
      );
    });
  });
}
