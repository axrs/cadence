import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/memory_job_store.dart';

final class Created {
  const Created(this.id);
  final String id;

  static const contract = Contract<Created>(name: 'Created', schema: ObjectRule(_read), toData: _toData);

  static Checked<Created> _read(ObjectReader f) {
    final id = f.required('id', const TextRule(minLength: 1));
    return f.build(() => Created(id.value));
  }

  static Object? _toData(Created e) => {'id': e.id};
}

final class _Tick extends JobHandler<DateTime> {
  const _Tick();

  @override
  Future<Checked<JobOutcome>> run(DateTime slot, JobContext ctx) async => const Pass(JobOutcome.done(note: 'ticked'));
}

JobHandler<DateTime> _tick(String _) => const _Tick();

const _tickJob = ScheduledJob<String>(name: 'Tick', schedule: Schedule.every(Duration(hours: 1)), create: _tick);

/// Builds an app with only the dev routes, which show the [activity].
App<Object?, Object?> devApp(DevActivity activity) => App.build<Object?, Object?>(
  routes: devToolRoutes<Object?>(const [], traces: RingBufferTraceStore(), activity: activity),
  root: null,
  work: const UnitOfWork.none(reason: 'no store'),
  security: const SecurityPolicy.strict(environment: .local),
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
).valueOrNull!;

/// Sends a request with the [method] to the [target] of the [tools], and gives the status and the JSON body.
Future<(int, Object?)> sendDev(App<Object?, Object?> tools, HttpMethod method, String target) async {
  final response = await tools(
    RawRequest(
      method: method,
      uri: Uri.parse(target),
      headers: const Headers.empty(),
      body: RequestBody.empty(),
      meta: const RequestMeta(requestId: RequestId('req_dev'), source: 'test'),
    ),
  );
  final bytes = response.body.bytes;
  return (response.status, bytes == null || bytes.isEmpty ? null : jsonDecode(utf8.decode(bytes)));
}

void main() {
  late MkClock clock;
  late FakeOutboxStore outbox;
  late MemoryJobStore store;
  late List<String> delivered;
  late DevActivity activity;
  late App<String, String> app;

  setUp(() {
    clock = MkClock(DateTime.utc(2026, 12, 8, 10, 0, 30));
    outbox = FakeOutboxStore(clock: clock);
    store = MemoryJobStore(now: clock.now);
    delivered = [];
    activity = DevActivity(clock: clock);
    app = App.build<String, String>(
      routes: const [],
      root: 'deps',
      work: FakeUnitOfWork<String>(),
      effects: EffectHandling(
        registry: EffectRegistry<String>([
          EffectRoute.outbox<Created, String>(
            Created.contract,
            handle: (e, ctx, deps) async {
              delivered.add(e.id);
              return Checked.ok;
            },
          ),
        ]),
        outbox: (_) => outbox,
        relay: const RelayJobOptions(batch: 10),
      ),
      jobs: Jobs(registry: JobRegistry([_tickJob]), store: (_) => store),
    ).valueOrNull!;
  });

  Future<void> append(String id) => outbox.append([
    EffectEnvelope(
      effectId: EffectId(id),
      type: 'Created',
      data: {'id': id},
      eager: false,
      requestId: RequestId('req_$id'),
      traceId: 'trace_$id',
      endpoint: 'CreateThing',
      recordedAt: clock.now(),
    ),
  ]);

  group('the observed runner', () {
    setUp(() async {
      final runner = activity.observe(JobRunner.of(app, clock: clock));
      await append('e1');
      await runner.schedule();
      await runner.runOnce(queue: RelayJobOptions.queue);
      await runner.runOnce();
    });

    test('runs the jobs and delivers the outbox entry', () {
      expect(delivered, ['e1']);
    });

    test('records the outbox entry that it changes', () {
      final entry = activity.outbox.single;
      expect((entry['effectId'], entry['type'], entry['state']), ('e1', 'Created', 'delivered'));
      expect((entry['requestId'], entry['attempt']), ('req_e1', 1));
    });

    test('records the jobs that it changes, with their notes', () {
      expect(
        {for (final job in activity.jobs) job['name']: job['state']},
        {'Tick': 'done', RelayJobOptions.name: 'done'},
      );
      expect((activity.jobs.first['name'], activity.jobs.first['note']), ('Tick', 'ticked'));
    });
  });

  test('the observed runner schedules the scheduled jobs', () async {
    final runner = activity.observe(JobRunner.of(app, clock: clock));
    expect((await runner.schedule()).valueOrNull!.enqueued, hasLength(2));
  });

  test('the observed runner keeps the operations store, so an operation does not stay pending', () {
    final memory = InMemoryOperationStore();
    OperationStore operations(String _) => memory;
    final runner = JobRunner<String, String>(
      root: 'root',
      jobs: JobRegistry([_tickJob]),
      effects: EffectRegistry<String>(const []),
      operations: operations,
    );
    expect(activity.observe(runner).operationsBuilder, same(runner.operationsBuilder));
  });

  test('the registry has each job, and the schedule and the next slot of a scheduled job', () {
    activity.observe(JobRunner.of(app, clock: clock));
    final tick = activity.registry.firstWhere((job) => job['name'] == 'Tick');
    expect(
      (tick['queue'], tick['schedule'], tick['next']),
      ('standard', 'Schedule.every(1:00:00.000000)', '2026-12-08T11:00:00.000Z'),
    );
    expect(activity.registry.map((job) => job['name']), contains(RelayJobOptions.name));
  });

  test('runNow runs a scheduled job one time, and an unknown job gives NotFound', () async {
    expect((await activity.runNow('Tick')).issuesOrNull!.single.kind, isA<NotFound>());
    activity.observe(JobRunner.of(app, clock: clock));
    final run = (await activity.runNow('Tick')).valueOrNull!;
    expect((run['name'], run['state'], run['attempt']), ('Tick', 'done', 1));
    expect(store.queued, isEmpty);
    expect((await activity.runNow('Other')).issuesOrNull!.single.kind, isA<NotFound>());
  });

  group('the dev routes', () {
    late App<Object?, Object?> tools;
    setUp(() {
      activity.observe(JobRunner.of(app, clock: clock));
      tools = devApp(activity);
    });

    test('run a job', () async {
      final (ran, run) = await sendDev(tools, HttpMethod.post, '/_cadence/api/jobs/Tick/run');
      expect((ran, (run! as Map<String, Object?>)['state']), (200, 'done'));
    });

    test('give 404 for an unknown job', () async {
      expect((await sendDev(tools, HttpMethod.post, '/_cadence/api/jobs/Nope/run')).$1, 404);
    });

    test('give the runs of the jobs', () async {
      await sendDev(tools, HttpMethod.post, '/_cadence/api/jobs/Tick/run');
      final (_, jobs) = await sendDev(tools, HttpMethod.get, '/_cadence/api/jobs');
      expect((jobs! as Map<String, Object?>)['runs'], hasLength(1));
    });

    test('give the outbox', () async {
      final (_, entries) = await sendDev(tools, HttpMethod.get, '/_cadence/api/outbox');
      expect(entries, {'entries': <Object?>[]});
    });
  });
}
