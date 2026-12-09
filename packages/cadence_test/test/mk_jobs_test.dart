import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

Object? _same(String value) => value;

const fileKey = Contract<String>(name: 'IncomingFileKey', schema: TextRule(minLength: 1), toData: _same);

/// Does what the key says: `files/flaky` fails two times, `files/broken` is not found, `files/throw` throws.
final class ThumbnailsHandler extends JobHandler<String> {
  const ThumbnailsHandler();

  @override
  Future<Checked<JobOutcome>> run(String job, JobContext ctx) async {
    ctx.note('key', job);
    return switch (job) {
      'files/flaky' when ctx.attempt < 3 => Fail(Issues.single(const UpstreamTimedOut('images'))),
      'files/broken' => Fail(Issues.single(const NotFound('file', id: 'broken'))),
      'files/throw' => throw StateError('broken'),
      _ => Pass(JobOutcome.done(note: 'attempt ${ctx.attempt}')),
    };
  }
}

final class SlotHandler extends JobHandler<DateTime> {
  const SlotHandler();

  @override
  Future<Checked<JobOutcome>> run(DateTime job, JobContext ctx) async => const Pass(JobOutcome.done());
}

JobHandler<String> _thumbnails(String _) => const ThumbnailsHandler();
JobHandler<DateTime> _slot(String _) => const SlotHandler();

const thumbnails = Job<String, String>(name: 'GenerateThumbnails', incoming: fileKey, create: _thumbnails);

/// Enqueues the job `GenerateThumbnails` for the same key, as the next step of a chain.
final class ChainHandler extends JobHandler<String> {
  const ChainHandler();

  @override
  Future<Checked<JobOutcome>> run(String job, JobContext ctx) async {
    ctx.effects.enqueue(thumbnails, job);
    return const Pass(JobOutcome.done());
  }
}

JobHandler<String> _chain(String _) => const ChainHandler();

const chain = Job<String, String>(name: 'Chain', incoming: fileKey, create: _chain);

const nightly = ScheduledJob<String>(name: 'Nightly', schedule: Schedule.cron('0 3 * * *'), create: _slot);

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

final class _Upload extends ActionHandler<String> {
  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    ctx.effects.enqueue(thumbnails, 'files/$incoming');
    return const Reply.noContent();
  }
}

final _upload = Route<String, String>.of(
  const Endpoint<String>(
    name: 'Upload',
    method: HttpMethod.post,
    path: '/uploads/:id',
    incoming: RequestContract<String>(name: 'IncomingUpload', read: _readId),
    authentication: .none,
    idempotency: Idempotency.notApplicable(reason: 'a test'),
    responses: {204: ResponseSpec.empty()},
  ),
  (_) => _Upload(),
);

void main() {
  MkApp<String> shop() => MkApp<String>(
    routes: [_upload],
    deps: 'deps',
    jobs: Jobs(registry: JobRegistry([thumbnails, nightly])),
    clock: MkClock(DateTime.utc(2026, 12, 8, 10)),
  );

  test('a request enqueues a job', () async {
    final app = shop();
    expect(await app.send(MkRequest.post('/uploads/ok')), hasStatus(204));
    expect(app.jobs.queued, orderedEquals([isJob(thumbnails).having((key) => key, 'key', 'files/ok')]));
  });

  test('runQueued runs the queued job, and gives the report', () async {
    final app = shop();
    await app.send(MkRequest.post('/uploads/ok'));
    final report = await app.jobs.runQueued();
    expect(report, allJobsDone);
    expect(report.ran(thumbnails).single.decision.note, 'attempt 1');
    expect(app.jobs.queued, isEmpty);
    expect('$report', 'MkJobReport(GenerateThumbnails done)');
  });

  /// Builds an app with the job `GenerateThumbnails`, the [relay] options and the job store [store].
  // One test gives `null` for an app with no relay. The other test keeps the default options.
  // ignore: avoid-always-null-parameters
  App<String, String> built(FakeJobStore store, {RelayJobOptions? relay = const RelayJobOptions(batch: 7)}) =>
      expectPass(
        App.build<String, String>(
          routes: [_upload],
          root: 'deps',
          work: FakeUnitOfWork<String>(),
          effects: EffectHandling(outbox: (_) => FakeOutboxStore(), relay: relay),
          jobs: Jobs(registry: JobRegistry([thumbnails]), store: (_) => store),
          rateLimits: const RateLimits.none(reason: 'a test'),
          observability: Observability(logs: LogPolicy.json(write: (_) {})),
        ),
      );

  test('MkApp.of keeps the options of the relay, and one route that enqueues jobs', () {
    final app = MkApp.of(built(FakeJobStore()));
    final relays = app.app.jobRegistry.jobs
        .where((job) => job.name == RelayJobOptions.name)
        .map((job) => job.create('deps'));
    expect(
      relays,
      orderedEquals([isA<OutboxRelayHandler<String, String>>().having((relay) => relay.options.batch, 'batch', 7)]),
    );
    expect(app.app.effectRegistry.routes.where((route) => route.name == EnqueueJob.routeName), hasLength(1));
  });

  test('MkApp.of gives the jobs the stores of the test, not the store of the app', () async {
    final store = FakeJobStore();
    final app = MkApp.of(built(store));
    expect(await app.send(MkRequest.post('/uploads/ok')), hasStatus(204));
    expect(app.jobs.queued, hasLength(1));
    expect(store.jobs, isEmpty);
  });

  test('MkApp.of keeps an app with no relay job with no relay job', () {
    final app = MkApp.of(built(FakeJobStore(), relay: null));
    expect(app.app.jobRegistry.jobs.map((job) => job.name), ['GenerateThumbnails']);
  });

  test('runQueued delivers the outbox entries that the request did not deliver', () async {
    final app = shop();
    await app.jobs.enqueue(thumbnails, 'files/ok');
    expect(await app.jobs.relay(), 0);
    expect((await app.jobs.runQueued()).attempts, 1);
  });

  test('runUntilSettled advances the clock through the backoff', () async {
    final app = shop();
    await app.jobs.enqueue(thumbnails, 'files/flaky');
    final report = await app.jobs.runUntilSettled();
    expect(report.attempts, 3);
    expect(report.withNext(.retried), hasLength(2));
    expect(app.clock.now().isAfter(DateTime.utc(2026, 12, 8, 10)), isTrue);
    expect(app.jobs.store.withState(.done), hasLength(1));
  });

  test('runUntilSettled also runs a job that a job enqueued', () async {
    final app = MkApp<String>(
      routes: [_upload],
      deps: 'deps',
      jobs: Jobs(registry: JobRegistry([thumbnails, chain])),
      clock: MkClock(DateTime.utc(2026, 12, 8, 10)),
    );
    await app.jobs.enqueue(chain, 'files/ok');
    final report = await app.jobs.runUntilSettled();
    expect((report.ran(chain).length, report.ran(thumbnails).length), (1, 1));
    expect(app.jobs.store.withState(.done), hasLength(2));
  });

  test('runUntilSettled fails the test if the jobs do not settle', () async {
    final app = shop();
    await app.jobs.enqueue(thumbnails, 'files/flaky');
    await expectLater(app.jobs.runUntilSettled(maxRounds: 1), throwsA(isA<TestFailure>()));
  });

  test('runDue runs the due slots of the scheduled jobs', () async {
    final app = shop();
    expect((await app.jobs.runDue()).ran(nightly), isEmpty);
    app.clock.advance(const Duration(hours: 17));
    expect((await app.jobs.runDue()).ran(nightly), hasLength(1));
  });

  group('allJobsDone', () {
    test('fails for a report with a job that is not done, and tells why', () async {
      final app = shop();
      await app.jobs.enqueue(thumbnails, 'files/broken');
      final report = await app.jobs.runQueued();
      expect(report, isNot(allJobsDone));
      final description = allJobsDone.describeMismatch(report, StringDescription(), {}, false).toString();
      expect(description, 'GenerateThumbnails is dead with [cadence.not_found]');
    });

    test('fails for a report with no job', () {
      expect(MkJobReport(const []), isNot(allJobsDone));
      expect(
        allJobsDone.describeMismatch(MkJobReport(const []), StringDescription(), {}, false).toString(),
        'ran no job',
      );
    });
  });

  group('isJob', () {
    QueuedJob queued(String name, Object? input) => QueuedJob(
      jobId: const JobId('j'),
      name: name,
      input: input,
      enqueuedAt: DateTime.utc(2026),
      dueAt: DateTime.utc(2026),
    );

    String mismatch(Matcher matcher, Object? item) {
      final state = <Object?, Object?>{};
      matcher.matches(item, state);
      return matcher.describeMismatch(item, StringDescription(), state, false).toString();
    }

    final matcher = isJob(thumbnails).having((key) => key, 'key', 'files/1');

    test('agrees with the job of the name and the feature', () {
      expect(queued('GenerateThumbnails', 'files/1'), matcher);
    });

    for (final (name, item, text) in [
      ('another name', queued('Other', 'files/1'), 'has the name Other'),
      (
        'an input that does not parse',
        queued('GenerateThumbnails', ''),
        'has an input that does not parse: [cadence.too_small]',
      ),
      ('another feature', queued('GenerateThumbnails', 'files/2'), "has key 'files/2'"),
      ('a value that is not a job', 'text', 'is not a QueuedJob'),
    ]) {
      test('tells $name', () {
        expect(mismatch(matcher, item), text);
      });
    }

    test('describes the job and the feature', () {
      expect(
        StringDescription().addDescriptionOf(matcher).toString(),
        "a queued job GenerateThumbnails with key 'files/1'",
      );
    });
  });

  group('JobProbe', () {
    test('runs a handler with no app, and keeps the context and the notes', () async {
      final probe = JobProbe(const ThumbnailsHandler());
      expect(await probe.run('files/flaky', attempt: 3), isA<Pass<JobOutcome>>());
      expect(probe.lastContext!.attempt, 3);
      expect(probe.notes, {'key': 'files/flaky'});
      expect(probe.effects, isEmpty);
    });

    test('gives the Fail of the handler at the next attempt', () async {
      final probe = JobProbe(const ThumbnailsHandler());
      await probe.run('files/flaky', attempt: 3);
      expect((await probe.run('files/flaky')).issuesOrNull!.single.code, 'cadence.upstream_timeout');
      expect('$probe', 'JobProbe(Probe)');
    });

    test('gives Unexpected if the handler throws', () async {
      final result = await JobProbe(const ThumbnailsHandler()).run('files/throw');
      expect(result.issuesOrNull!.single.kind, isA<Unexpected>());
    });
  });

  test('expectJobContracts checks the contract of each job', () {
    expectJobContracts(shop().app);
  });

  group('FakeJobStore', () {
    final job = QueuedJob(
      jobId: const JobId('a'),
      name: 'A',
      input: 1,
      enqueuedAt: DateTime.utc(2026),
      dueAt: DateTime.utc(2026),
    );

    test('failNext fails the next call, and the call does not change the store', () async {
      final store = FakeJobStore()..failNext(Issues.single(const Unavailable()));
      expect((await store.enqueue(job)).isFail, isTrue);
      expect(store.jobs, isEmpty);
    });

    test('the call after failNext passes', () async {
      final store = FakeJobStore()..failNext(Issues.single(const Unavailable()));
      await store.enqueue(job);
      expect((await store.enqueue(job)).isPass, isTrue);
      expect(store.log, ['enqueue a']);
      expect(('$store', '${store.jobs['a']}'), ('FakeJobStore(1 jobs)', 'FakeJob(A, a, queued)'));
    });

    test('finish of a job that is not there is NotFound', () async {
      expect(
        (await FakeJobStore().finish(const JobId('missing'), state: .done)).issuesOrNull!.single.code,
        'cadence.not_found',
      );
    });
  });
}
