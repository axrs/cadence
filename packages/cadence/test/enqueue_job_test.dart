import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/memory_job_store.dart';

Object? _same(String value) => value;

const fileKey = Contract<String>(name: 'IncomingFileKey', schema: TextRule(minLength: 1), toData: _same);

/// The dependencies of the test app: the job store.
typedef Deps = MemoryJobStore;

final class NoopHandler extends JobHandler<String> {
  const NoopHandler();

  @override
  Future<Checked<JobOutcome>> run(String job, JobContext ctx) async => const Pass(JobOutcome.done());
}

final thumbnails = Job<String, Deps>(name: 'GenerateThumbnails', incoming: fileKey, create: (_) => const NoopHandler());
final unregistered = Job<String, Deps>(name: 'Unregistered', incoming: fileKey, create: (_) => const NoopHandler());

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

/// Records jobs. The id changes what it does:
///
/// - `bad`: enqueues a job with an empty key, which the contract refuses.
/// - `unknown`: enqueues a job that is not in the registry.
/// - `missing`: enqueues a job, and gives `404`, so the request rolls back.
/// - Else: enqueues the job, once more with a delay and a dedupe key, and gives `204`.
final class _Upload extends ActionHandler<String> {
  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    switch (incoming) {
      case 'bad':
        ctx.effects.enqueue(thumbnails, '');
      case 'unknown':
        ctx.effects.enqueue(unregistered, 'files/1');
      case 'missing':
        ctx.effects.enqueue(thumbnails, 'files/1');
        return Reply.fail(NotFound('file', id: incoming));
      default:
        ctx.effects
          ..enqueue(thumbnails, 'files/$incoming')
          ..enqueue(thumbnails, 'files/$incoming', delay: const Duration(minutes: 5), dedupeKey: 'thumbs:$incoming');
    }
    return const Reply.noContent();
  }
}

final _route = Route<String, Deps>.of(
  const Endpoint<String>(
    name: 'Upload',
    method: HttpMethod.post,
    path: '/uploads/:id',
    incoming: RequestContract<String>(name: 'IncomingUpload', read: _readId),
    authentication: .none,
    idempotency: Idempotency.notApplicable(reason: 'a test'),
    responses: {204: ResponseSpec.empty()},
    issues: {NotFound.info},
  ),
  (_) => _Upload(),
);

void main() {
  late MkClock clock;
  late FakeOutboxStore outbox;
  late MemoryJobStore store;
  late App<Deps, Deps> app;

  setUp(() {
    clock = MkClock(DateTime.utc(2026, 12, 8, 10));
    outbox = FakeOutboxStore(clock: clock);
    store = MemoryJobStore();
    app = App.build<Deps, Deps>(
      routes: [_route],
      root: store,
      work: FakeUnitOfWork<Deps>(),
      effects: EffectHandling(outbox: (_) => outbox),
      jobs: Jobs(registry: JobRegistry([thumbnails]), store: (deps) => deps),
      observability: Observability(logs: LogPolicy.json(write: (_) {})),
      clock: clock,
    ).valueOrNull!;
  });

  Future<Handled> post(String id, {bool afterResponse = true}) async {
    final handled = await app.handle(MkRequest.post('/uploads/$id').toRaw().valueOrNull!);
    if (afterResponse) await handled.afterResponse?.call();
    return handled;
  }

  test('enqueue records an EnqueueJob with the Data of the input', () {
    final effects = Effects()..enqueue(thumbnails, 'files/1', dedupeKey: 'k');
    final effect = effects.recorded.single as EnqueueJob;
    expect(
      (effect.job, effect.input.valueOrNull, effect.delay, effect.dedupeKey),
      (
        'GenerateThumbnails',
        'files/1',
        Duration.zero,
        'k',
      ),
    );
    expect(effect, EnqueueJob.of(thumbnails, 'files/1', dedupeKey: 'k'));
    expect(EnqueueJob.of(thumbnails, 'a', delay: const Duration(seconds: -1)).delay, Duration.zero);
    expect(
      '${EnqueueJob.of(thumbnails, 'a', delay: const Duration(seconds: 1))}',
      'EnqueueJob(GenerateThumbnails, delay 0:00:01.000000)',
    );
  });

  test('a refused effect keeps the name of the job and the issues', () {
    final issues = Issues.single(const Malformed('input'));
    final effect = EnqueueJob.refused(thumbnails, issues);
    expect((effect.job, effect.input.issuesOrNull, effect.delay), ('GenerateThumbnails', issues, Duration.zero));
  });

  test('a commit stores the jobs in the outbox, and not yet in the job store', () async {
    final handled = await post('1', afterResponse: false);
    expect(handled.response.status, 204);
    expect(outbox.log.where((line) => line.startsWith('append')), hasLength(2));
    expect(store.queued, isEmpty);
  });

  group('after the response', () {
    Future<Handled> delivered() async {
      final handled = await post('1', afterResponse: false);
      await handled.afterResponse!();
      return handled;
    }

    test('the job store has each job, with the id of its effect', () async {
      final handled = await delivered();
      final [first, second] = store.queued;
      final ids = handled.effects.map((effect) => effect.record.effectId).toList();
      expect(
        (first.jobId, first.name, first.input, first.dueAt),
        (ids[0], 'GenerateThumbnails', 'files/1', first.enqueuedAt),
      );
      expect((second.jobId, second.dedupeKey), (ids[1], 'thumbs:1'));
    });

    test('a job with a delay is due after the delay', () async {
      await delivered();
      final second = store.queued.last;
      expect(second.dueAt.difference(second.enqueuedAt), const Duration(minutes: 5));
    });

    test('each job links to the request and to the server span of the request', () async {
      final handled = await delivered();
      expect(store.queued.first.requestId, 'req_test');
      expect(store.queued.first.traceparent, handled.trace.span.traceparent);
      expect(outbox.records.first.envelope.traceparent, handled.trace.span.traceparent);
    });

    test('the engine gives each effect the time of the clock of the app', () async {
      await delivered();
      expect(outbox.records.first.envelope.recordedAt, DateTime.utc(2026, 12, 8, 10));
    });
  });

  test('the relay gives each job that the engine did not give', () async {
    await post('2', afterResponse: false);
    clock.advance(const Duration(minutes: 1));
    final relay = OutboxRelay.of(app, clock: clock).valueOrNull!;
    final report = (await relay.runOnce()).valueOrNull!;
    expect(report.delivered, 2);
    expect(store.queued.map((job) => job.input), ['files/2', 'files/2']);
  });

  test('a request that rolls back enqueues no job', () async {
    final handled = await post('missing');
    expect(handled.response.status, 404);
    expect(outbox.log.where((line) => line.startsWith('append')), isEmpty);
    expect(store.queued, isEmpty);
  });

  test('an input that the contract of the job refuses fails the request with 500', () async {
    final handled = await post('bad');
    expect(handled.response.status, 500);
    expect(store.queued, isEmpty);
  });

  test('a job that is not in the registry fails the request with 500', () async {
    final handled = await post('unknown');
    expect(handled.response.status, 500);
    expect(store.queued, isEmpty);
  });

  group('the route', () {
    EffectRoute<Deps> route() => app.effectRegistry.routeNamed(EnqueueJob.routeName)!;

    test('encodes an EnqueueJob, and decodes the same effect', () {
      final data = route().encode(EnqueueJob.of(thumbnails, 'files/1', dedupeKey: 'k')).valueOrNull;
      expect(data, {'job': 'GenerateThumbnails', 'input': 'files/1', 'delayMs': 0, 'dedupeKey': 'k'});
      expect(route().decode(data).valueOrNull, EnqueueJob.of(thumbnails, 'files/1', dedupeKey: 'k'));
    });

    for (final bad in <Object?>[
      'x',
      {'job': 'GenerateThumbnails', 'delayMs': -1},
      {'job': 'GenerateThumbnails', 'dedupeKey': 1},
      {'job': 'Other'},
    ]) {
      test('refuses the Data $bad', () {
        expect(route().decode(bad).issuesOrNull!.single.code, 'cadence.contract_violation');
      });
    }

    test('gives the allowed jobs for an unknown job', () {
      final unknown = route().decode({'job': 'Other'}).issuesOrNull!.single.causes!.single;
      expect((unknown.code, unknown.at.pointer), ('cadence.not_one_of', '/job'));
      expect(unknown.params, {
        'allowed': ['GenerateThumbnails'],
      });
    });
  });

  group('App.build', () {
    test('fails if the app has jobs and no job store', () {
      final result = App.build<Deps, Deps>(
        routes: const [],
        root: store,
        work: FakeUnitOfWork<Deps>(),
        effects: EffectHandling(outbox: (_) => outbox),
        jobs: Jobs(registry: JobRegistry([thumbnails])),
      );
      expect(result.issuesOrNull!.map((issue) => issue.at.pointer), ['/settings/jobs.store']);
    });

    test('needs an outbox and a work for the jobs', () {
      final result = App.build<Deps, Deps>(
        routes: const [],
        root: store,
        work: const UnitOfWork.none(reason: 'test'),
        jobs: Jobs(registry: JobRegistry([thumbnails]), store: (deps) => deps),
      );
      expect(result.issuesOrNull!.map((issue) => issue.at.pointer), ['/settings/work', '/settings/effects.outbox']);
    });

    test('adds no route if the app has no jobs', () {
      final result = App.build<Deps, Deps>(
        routes: const [],
        root: store,
        work: const UnitOfWork.none(reason: 't'),
      );
      expect(result.valueOrNull!.effectRegistry.routes, isEmpty);
    });
  });
}
