import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence/src/effect/effect_settler.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/memory_job_store.dart';
import 'support/memory_work.dart' show get;

Object? _same(String value) => value;

const command = Contract<String>(name: 'IncomingCommand', schema: TextRule(minLength: 1), toData: _same);

/// An event that goes through the outbox.
final class Indexed {
  const Indexed(this.key);
  final String key;

  static const contract = Contract<Indexed>(name: 'Indexed', schema: ObjectRule(_read), toData: _toData);

  static Checked<Indexed> _read(ObjectReader f) {
    final key = f.required('key', const TextRule(minLength: 1));
    return f.build(() => Indexed(key.value));
  }

  static Object? _toData(Indexed e) => {'key': e.key};
}

/// An effect that goes after the commit. A path that ends with `/fail` fails.
final class Purged {
  const Purged(this.path);
  final String path;
}

/// An effect with no route.
final class Stray {
  const Stray();
}

/// The effect handlers write to this log.
final handled = <String>[];

final registry = EffectRegistry<String>([
  EffectRoute.outbox<Indexed, String>(Indexed.contract, handle: (e, ctx, _) async => Checked.ok),
  EffectRoute.afterCommit<Purged, String>(
    handle: (e, ctx, deps) async {
      if (e.path.endsWith('/fail')) return Fail(Issues.single(const UpstreamFailed('cdn')));
      handled.add('purged ${e.path} with $deps for ${ctx.requestId}');
      return Checked.ok;
    },
  ),
]);

/// Records the number of `Purged` effects that the path or the input gives.
void recordPurges(Effects effects, int count) {
  for (var i = 0; i < count; i++) {
    effects.record(Purged('/p$i'));
  }
}

Checked<String> readCount(RequestReader r) {
  final count = r.path('count', const TextRule());
  return r.build(() => count.value);
}

final class PurgeHandler extends ActionHandler<String> {
  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    recordPurges(ctx.effects, int.parse(incoming));
    return const Reply.noContent();
  }
}

const endpoint = Endpoint<String>(
  name: 'Purge',
  method: HttpMethod.get,
  path: '/purge/:count',
  incoming: RequestContract<String>(name: 'IncomingPurge', read: readCount),
  authentication: .none,
  responses: {},
);

final class PurgeJob extends JobHandler<String> {
  const PurgeJob(this.deps);
  final String deps;

  @override
  Future<Checked<JobOutcome>> run(String job, JobContext ctx) async {
    recordPurges(ctx.effects, int.parse(job));
    return const Pass(JobOutcome.done());
  }
}

const purgeJob = Job<String, String>(name: 'PurgeAll', incoming: command, create: PurgeJob.new);

Checked<App<String, String>> build({UnitOfWork<String, String>? work, int maxEffects = 2}) => App.build(
  routes: [Route.of(endpoint, (_) => PurgeHandler())],
  root: 'deps',
  work: work ?? FakeUnitOfWork<String>(),
  effects: EffectHandling(registry: registry, outbox: (_) => FakeOutboxStore(), maxEffects: maxEffects),
  jobs: Jobs(registry: JobRegistry([purgeJob]), store: (_) => MemoryJobStore()),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
);

List<Issue> settleIssues(DecisionTrace trace) => [
  for (final step in trace.steps)
    if (step case NodeVisited(node: Node.settle, :final issues?)) ...issues,
];

void main() {
  setUp(handled.clear);

  group('the limit of the effects of a request', () {
    test('a request within the limit delivers its effects', () async {
      final kept = await build(work: FakeUnitOfWork<String>()).valueOrNull!.handle(get('/purge/2'));
      await kept.afterResponse?.call();
      expect(kept.response.status, 204);
      expect(handled, ['purged /p0 with deps for req_1', 'purged /p1 with deps for req_1']);
    });

    test('a request with more effects than the limit gets 500, with no detail of the effects', () async {
      final refused = await build(work: FakeUnitOfWork<String>()).valueOrNull!.handle(get('/purge/3'));
      expect(refused.response.status, 500);
      expect(
        utf8.decode(refused.response.body.bytes!),
        allOf(contains('cadence.internal'), isNot(contains('effects'))),
      );
    });

    test('a request with more effects than the limit rolls back its work, and delivers nothing', () async {
      final work = FakeUnitOfWork<String>();
      final refused = await build(work: work).valueOrNull!.handle(get('/purge/3'));
      expect(refused.afterResponse, isNull);
      expect(work.log, ['begin#1', 'rollback#1']);
      expect(refused.effects.map((effect) => effect.status), everyElement(EffectStatus.discarded));
      expect(handled, isEmpty);
    });

    test('a request with more effects than the limit gives too_large at /effects', () async {
      final refused = await build().valueOrNull!.handle(get('/purge/3'));
      final issue = settleIssues(refused.trace).single;
      expect((issue.code, issue.at.pointer), ('cadence.too_large', '/effects'));
      expect(issue.params, const Bound(measure: .items, limit: 2).params);
    });

    test('a request with no unit of work has the same limit', () async {
      final app = App.build<String, String>(
        routes: [Route.of(endpoint, (_) => PurgeHandler())],
        root: 'deps',
        work: const UnitOfWork.none(reason: 'a test of the limit'),
        effects: EffectHandling(
          registry: EffectRegistry([EffectRoute.afterCommit<Purged, String>(handle: (_, _, _) async => Checked.ok)]),
          maxEffects: 2,
        ),
        observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
      ).valueOrNull!;
      final refused = await app.handle(get('/purge/3'));
      expect(refused.response.status, 500);
      expect(settleIssues(refused.trace).single.at.pointer, '/effects');
    });

    test('the default limit is 1,000 effects', () {
      expect(const EffectHandling<String>().maxEffects, 1000);
      expect(JobRunner.defaultMaxEffects, 1000);
    });

    test('App.build refuses a limit less than 1', () {
      final issues = build(maxEffects: 0).issuesOrNull!;
      expect(issues.map((issue) => (issue.code, issue.at.pointer)), [
        ('cadence.too_small', '/settings/effects.maxEffects'),
      ]);
      expect(build(maxEffects: 1), isPass());
    });

    test('a request and a job attempt share the limit, and give the same issue', () async {
      final app = build().valueOrNull!;
      final runner = JobRunner.of(app);
      expect(runner.maxEffects, 2);
      final attempt = await runner.attempt(
        QueuedJob(
          jobId: const JobId('job_1'),
          name: 'PurgeAll',
          input: '3',
          enqueuedAt: DateTime.utc(2026, 12, 13),
          dueAt: DateTime.utc(2026, 12, 13),
        ),
      );
      final request = settleIssues((await app.handle(get('/purge/3'))).trace).single;
      final job = attempt.issues!.single;
      expect([job.code, job.at.pointer, job.params], [request.code, request.at.pointer, request.params]);
      expect(JobRunner.of(app, maxEffects: 5).maxEffects, 5);
    });
  });

  group('EffectSettler', () {
    const settler = EffectSettler<String>(EffectRegistry.none(), maxEffects: 1);
    final at = DateTime.utc(2026, 12, 13);
    RecordedEffect record(Object effect, String id) => RecordedEffect(effect, effectId: EffectId(id), recordedAt: at);
    final full = EffectSettler<String>(registry, maxEffects: 10);
    final records = [record(const Indexed('k'), 'e1'), record(const Purged('/a'), 'e2')];
    final requestOrigin = EffectOrigin.request(
      id: 'req_1',
      endpoint: 'Purge',
      logger: Logger.none(),
      traceId: 'trace_1',
      traceparent: '00-tp',
      subject: 'usr_1',
    );

    test('check gives the limit first, then each type with no route', () {
      final records = [record(const Stray(), 'e1'), record(const Stray(), 'e2')];
      expect(settler.check(.request, records)!.single.hint, isA<Because>());
      expect(
        (settler.check(.job, records)!.single.hint! as Because).reason,
        'The attempt recorded 2 effects. Enqueue the work in more jobs.',
      );
      expect(full.check(.request, records)!.single.kind, isA<UnregisteredEffect>());
      expect(full.check(.job, [record(const Purged('/a'), 'e1')]), isNull);
    });

    test('envelopes take the fields of the effect', () {
      final request = full.envelopes(requestOrigin, records).valueOrNull!.single;
      expect((request.effectId, request.type), ('e1', 'Indexed'));
      expect(request.data, {'key': 'k'});
      expect(request.recordedAt, at);
    });

    test('envelopes take the fields of the origin of a request', () {
      final request = full.envelopes(requestOrigin, records).valueOrNull!.single;
      expect((request.requestId, request.endpoint, request.subject), ('req_1', 'Purge', 'usr_1'));
      expect((request.traceId, request.traceparent), ('trace_1', '00-tp'));
    });

    test('envelopes take the fields of the origin of a job', () {
      final origin = EffectOrigin.job(id: 'job_1', endpoint: 'PurgeAll', logger: Logger.none(), traceId: 'trace_2');
      final job = full.envelopes(origin, records).valueOrNull!.single;
      expect((job.requestId, job.endpoint, job.traceId, job.subject), ('job_1', 'PurgeAll', 'trace_2', null));
    });

    test('envelopes refuse an effect that its contract does not encode', () {
      expect(
        full.envelopes(EffectOrigin.job(id: 'j', endpoint: 'J', logger: Logger.none()), [
          record(const Indexed(''), 'e3'),
        ]),
        isFail(hasIssue(code: 'cadence.contract_violation')),
      );
    });

    test('deliver gives each afterCommit effect to its handler, and logs a failure with the origin', () async {
      final lines = <String>[];
      final logger = Logger(write: lines.add);
      final results = <String, bool>{};
      await full.deliver(
        EffectOrigin.job(id: 'job_1', endpoint: 'PurgeAll', logger: logger),
        [record(const Indexed('k'), 'e1'), record(const Purged('/a'), 'e2'), record(const Purged('/fail'), 'e3')],
        deps: () => 'deps',
        thrown: (_, _) => fail('the dependencies did not throw'),
        settled: (record, {required delivered}) => results[record.effectId] = delivered,
      );
      expect(handled, ['purged /a with deps for job_1']);
      expect(results, {'e2': true, 'e3': false});
      expect(
        lines.single,
        allOf(contains('"jobId":"job_1"'), contains('"effectId":"e3"'), contains('"job":"PurgeAll"')),
      );
    });

    test('deliver fails each effect if the dependencies throw', () async {
      final results = <String, bool>{};
      Object? error;
      await full.deliver(
        EffectOrigin.request(id: 'req_1', endpoint: 'Purge', logger: Logger.none()),
        [record(const Purged('/a'), 'e1')],
        deps: () => throw StateError('no deps'),
        thrown: (thrown, _) => error = thrown,
        settled: (record, {required delivered}) => results[record.effectId] = delivered,
      );
      expect(results, {'e1': false});
      expect(error, isA<StateError>());
      expect(handled, isEmpty);
    });
  });
}
