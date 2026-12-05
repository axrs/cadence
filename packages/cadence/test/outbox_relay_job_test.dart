import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/memory_job_store.dart';

/// An event that goes through the outbox.
final class ProductCreated {
  const ProductCreated(this.productId);
  final String productId;

  static const contract = Contract<ProductCreated>(name: 'ProductCreated', schema: ObjectRule(_read), toData: _toData);

  static Checked<ProductCreated> _read(ObjectReader f) {
    final id = f.required('productId', const TextRule(minLength: 1));
    return f.build(() => ProductCreated(id.value));
  }

  static Object? _toData(ProductCreated e) => {'productId': e.productId};
}

Object? _same(String value) => value;

const _input = Contract<String>(name: 'IncomingText', schema: TextRule(), toData: _same);

final class NothingHandler extends JobHandler<String> {
  const NothingHandler();

  @override
  Future<Checked<JobOutcome>> run(String job, JobContext ctx) async => const Pass(JobOutcome.done());
}

JobHandler<String> _create(String _) => const NothingHandler();

const nothing = Job<String, String>(name: 'Nothing', incoming: _input, create: _create);

void main() {
  late MkClock clock;
  late FakeOutboxStore outbox;
  late FakeUnitOfWork<String> work;
  late MemoryJobStore store;
  late List<String> handled;

  /// The time that each delivery takes.
  late Duration slow;

  setUp(() {
    clock = MkClock(DateTime.utc(2026, 12, 8, 10, 0, 30));
    outbox = FakeOutboxStore(clock: clock);
    work = FakeUnitOfWork<String>();
    store = MemoryJobStore(now: clock.now);
    handled = [];
    slow = .zero;
    claimsBeforeFail = null;
  });

  Checked<App<String, String>> build({
    // Most tests use the default relay. One test gives `null`, so the app has no relay job.
    // ignore: avoid-always-null-parameters
    RelayJobOptions? relay = const RelayJobOptions(batch: 2),
  }) => App.build<String, String>(
    routes: const [],
    root: 'deps',
    work: work,
    effects: EffectHandling(
      registry: EffectRegistry<String>([
        EffectRoute.outbox<ProductCreated, String>(
          ProductCreated.contract,
          handle: (e, ctx, deps) async {
            clock.advance(slow);
            handled.add(e.productId);
            return Checked.ok;
          },
        ),
      ]),
      outbox: (_) => _FlakyOutbox(outbox),
      relay: relay,
    ),
    jobs: Jobs(registry: JobRegistry([nothing]), store: (_) => store),
  );

  Future<void> append(List<String> ids) => outbox.append([
    for (final id in ids)
      EffectEnvelope(
        effectId: EffectId(id),
        type: 'ProductCreated',
        data: {'productId': id},
        eager: false,
        requestId: RequestId('req_$id'),
        traceId: 'trace_$id',
        endpoint: 'CreateProduct',
        recordedAt: clock.now(),
      ),
  ]);

  Future<JobResult> runRelay(JobRunner<String, String> runner) async {
    final slots = (await runner.schedule()).valueOrNull!.enqueued;
    expect([for (final slot in slots) slot.job], [RelayJobOptions.name]);
    return (await runner.runOnce(queue: RelayJobOptions.queue)).valueOrNull!.results.single;
  }

  test('the scheduler enqueues the relay, and a run delivers batches until the outbox is empty', () async {
    final app = build().valueOrNull!;
    final runner = JobRunner.of(app, clock: clock);
    await append(['p1', 'p2', 'p3']);
    final result = await runRelay(runner);
    expect((result.decision.next, result.decision.note), (JobNext.done, 'delivered 3, failed 0, dead 0'));
    expect(result.attempt.notes, {'batches': 3, 'delivered': 3, 'failed': 0, 'dead': 0});
    expect(handled, ['p1', 'p2', 'p3']);
    expect(store.queued.single.jobId, 'cadence.outbox_relay@2026-12-08T10:00:00.000Z');
  });

  test('a run stops after half of its time', () async {
    final runner = JobRunner.of(build().valueOrNull!, clock: clock);
    await append(['p1', 'p2', 'p3']);
    slow = const Duration(seconds: 20);
    final result = await runRelay(runner);
    expect(result.decision.note, 'delivered 2, failed 0, dead 0');
    expect(handled, ['p1', 'p2']);
  });

  test('a failed claim fails the run, and the run is not tried again', () async {
    final runner = JobRunner.of(build().valueOrNull!, clock: clock);
    outbox.failNext(Issues.single(const Unavailable()));
    final result = await runRelay(runner);
    expect(result.attempt.issues!.single.code, 'cadence.unavailable');
    expect(result.decision.next, JobNext.dead);
  });

  test('a failed claim after a batch keeps the result of the batch', () async {
    final runner = JobRunner.of(build().valueOrNull!, clock: clock);
    await append(['p1', 'p2', 'p3']);
    claimsBeforeFail = 1;
    final result = await runRelay(runner);
    expect((result.decision.next, result.decision.note), (JobNext.done, 'delivered 2, failed 0, dead 0'));
  });

  test('the relay job runs with no unit of work of its own, on its own queue', () {
    final relay = build().valueOrNull!.jobRegistry.named(RelayJobOptions.name)! as ScheduledJob<String>;
    expect(relay.scope, WorkScope.none);
    expect(relay.queue, RelayJobOptions.queue);
    expect(relay.schedule, const Schedule.every(Duration(minutes: 1)));
    expect((relay.catchUp, relay.overlap, relay.retry.attempts), (CatchUp.none, Overlap.skip, 1));
    expect(relay.timeout, const Duration(minutes: 1));
    expect('${const RelayJobOptions()}', 'RelayJobOptions(every: 0:01:00.000000, batch: 50)');
  });

  test('the build adds no relay job if the app turns it off', () {
    List<String> names(Checked<App<String, String>> app) => [
      for (final job in app.valueOrNull!.jobRegistry.jobs) job.name,
    ];
    expect(names(build(relay: null)), ['Nothing']);
  });

  test('a job of the app with the name of the relay is a startup error', () {
    final issues = App.build<String, String>(
      routes: const [],
      root: 'deps',
      work: work,
      effects: EffectHandling(outbox: (_) => outbox),
      jobs: Jobs(
        registry: JobRegistry([
          nothing,
          const Job<String, String>(name: RelayJobOptions.name, incoming: _input, create: _create),
        ]),
        store: (_) => store,
      ),
    ).issuesOrNull!;
    expect(issues.single.code, 'cadence.duplicate_item');
  });
}

/// The number of claims that pass before a claim fails, or `null` for no fail.
int? claimsBeforeFail;

/// An outbox store that fails a claim after [claimsBeforeFail] claims.
final class _FlakyOutbox implements OutboxStore {
  _FlakyOutbox(this.inner);
  final OutboxStore inner;

  @override
  Future<Checked<void>> append(List<EffectEnvelope> envelopes) => inner.append(envelopes);

  @override
  Future<Checked<List<OutboxEntry>>> claim({
    required int limit,
    required Duration lease,
    required Duration eagerGrace,
  }) async {
    if (claimsBeforeFail case final count?) {
      if (count == 0) return Fail(Issues.single(const Unavailable()));
      claimsBeforeFail = count - 1;
    }
    return inner.claim(limit: limit, lease: lease, eagerGrace: eagerGrace);
  }

  @override
  Future<Checked<void>> delivered(String effectId, {int? attempt}) =>
      inner.delivered(EffectId(effectId), attempt: attempt);

  @override
  Future<Checked<void>> retryLater(String effectId, {required DateTime at, required Issues issues, int? attempt}) =>
      inner.retryLater(EffectId(effectId), at: at, issues: issues, attempt: attempt);

  @override
  Future<Checked<void>> dead(String effectId, {required Issues issues, int? attempt}) =>
      inner.dead(EffectId(effectId), issues: issues, attempt: attempt);
}
