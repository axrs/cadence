import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// An event that goes through the outbox.
final class ProductCreated {
  const ProductCreated(this.productId);
  final String productId;

  static const contract = Contract<ProductCreated>(
    name: 'ProductCreated',
    schema: ObjectRule(_read),
    toData: _toData,
  );

  static Checked<ProductCreated> _read(ObjectReader f) {
    final id = f.required('productId', const TextRule(minLength: 1));
    return f.build(() => ProductCreated(id()));
  }

  static Object? _toData(ProductCreated e) => {'productId': e.productId};
}

final _start = DateTime.utc(2026, 12, 8, 10);
const _backoff = Backoff.exponential(first: Duration(seconds: 30), max: Duration(minutes: 5), jitter: false);

EffectEnvelope _envelope(String id, {Object? data, String type = 'ProductCreated', bool eager = false}) =>
    EffectEnvelope(
      effectId: id,
      type: type,
      data: data ?? {'productId': 'prd_$id'},
      eager: eager,
      requestId: 'req_$id',
      traceId: 'trace_$id',
      endpoint: 'CreateProduct',
      recordedAt: _start,
    );

void main() {
  late MkClock clock;
  late FakeOutboxStore outbox;
  late FakeUnitOfWork<String> work;
  late List<String> handled;
  late List<EffectContext> contexts;

  /// The handler fails for the products in this set.
  late Set<String> failing;

  setUp(() {
    clock = MkClock(_start);
    outbox = FakeOutboxStore(clock: clock);
    work = FakeUnitOfWork<String>();
    handled = [];
    contexts = [];
    failing = {};
  });

  EffectRegistry<String> effects() => EffectRegistry<String>([
    EffectRoute.outbox<ProductCreated, String>(
      ProductCreated.contract,
      handle: (e, ctx, deps) async {
        contexts.add(ctx);
        if (failing.contains(e.productId)) return Fail(Issues.single(const Unavailable()));
        if (e.productId == 'prd_throws') throw StateError('boom');
        handled.add('${e.productId} $deps');
        return Checked.ok;
      },
    ),
  ]);

  OutboxRelay<String, String> relay({int batch = 50}) => OutboxRelay<String, String>(
    root: 'deps',
    work: work,
    outbox: (_) => outbox,
    effects: effects(),
    batch: batch,
    backoff: _backoff,
    clock: clock,
  );

  test('runOnce claims a batch in one work, and delivers each entry in its own work', () async {
    await outbox.append([_envelope('a'), _envelope('b')]);
    final report = (await relay().runOnce()).valueOrNull!;
    expect((report.claimed, report.delivered, report.failed), (2, 2, 0));
    expect(handled, ['prd_a deps', 'prd_b deps'], reason: 'the handler gets the dependencies of the work');
    expect(work.log, ['begin#1', 'commit#1', 'begin#2', 'commit#2', 'begin#3', 'commit#3']);
    expect(outbox.log.skip(2), ['claim 2', 'delivered a', 'delivered b']);
    expect(outbox.pending, isEmpty);
  });

  test('the handler gets the facts of the envelope, the attempt and a deadline at the end of the lease', () async {
    await outbox.append([_envelope('a')]);
    await relay().runOnce();
    final ctx = contexts.single;
    expect((ctx.effectId, ctx.type, ctx.attempt), ('a', 'ProductCreated', 1));
    expect((ctx.requestId, ctx.traceId, ctx.recordedAt), ('req_a', 'trace_a', _start));
    expect(ctx.deadline, _start.add(const Duration(minutes: 2)));
  });

  test('runOnce claims a maximum of batch entries', () async {
    await outbox.append([_envelope('a'), _envelope('b'), _envelope('c')]);
    expect((await relay(batch: 2).runOnce()).valueOrNull!.claimed, 2);
    expect((await relay(batch: 2).runOnce()).valueOrNull!.claimed, 1);
    expect((await relay(batch: 2).runOnce()).valueOrNull!.claimed, 0);
  });

  test('a failed delivery rolls back its work only, and the entry is due again after the backoff', () async {
    failing = {'prd_a'};
    await outbox.append([_envelope('a'), _envelope('b')]);
    final report = (await relay().runOnce()).valueOrNull!;
    expect((report.claimed, report.delivered), (2, 1));
    expect(report.failures['a'], hasIssue(code: 'cadence.unavailable'));
    expect(work.log, ['begin#1', 'commit#1', 'begin#2', 'rollback#2', 'begin#3', 'commit#3', 'begin#4', 'commit#4']);
    expect(outbox.log.skip(2), ['claim 2', 'retry_later a', 'delivered b']);
    expect(outbox.pending.single.issues, report.failures['a']);

    clock.advance(const Duration(seconds: 29));
    expect((await relay().runOnce()).valueOrNull!.claimed, 0, reason: 'the first retry waits 30 seconds');
    clock.advance(const Duration(seconds: 1));
    expect((await relay().runOnce()).valueOrNull!.failed, 1);
    expect(contexts.last.attempt, 2);

    clock.advance(const Duration(seconds: 59));
    expect((await relay().runOnce()).valueOrNull!.claimed, 0, reason: 'the second retry waits 60 seconds');
    failing = {};
    clock.advance(const Duration(seconds: 1));
    expect((await relay().runOnce()).valueOrNull!.delivered, 1);
    expect(contexts.last.attempt, 3);
  });

  test('a handler that throws is a failure with Unexpected, and the work rolls back', () async {
    await outbox.append([
      _envelope('throws', data: {'productId': 'prd_throws'}),
    ]);
    final report = (await relay().runOnce()).valueOrNull!;
    expect(report.failures['throws'], hasIssue(code: 'cadence.unexpected'));
    expect(work.log, ['begin#1', 'commit#1', 'begin#2', 'rollback#2', 'begin#3', 'commit#3']);
  });

  test('Data that the contract does not parse, and a type with no route, are failures', () async {
    await outbox.append([
      _envelope('bad', data: {'productId': ''}),
      _envelope('unknown', type: 'ProductDeleted'),
    ]);
    final report = (await relay().runOnce()).valueOrNull!;
    expect(report.failures['bad'], hasIssue(code: 'cadence.contract_violation'));
    expect(report.failures['unknown'], hasIssue(code: 'cadence.unexpected'));
    expect(handled, isEmpty);
    expect(outbox.pending, hasLength(2));
  });

  test('an entry of a relay that stopped is claimed again when its lease ends', () async {
    await outbox.append([_envelope('a')]);
    // An other relay claims the entry, and stops before the delivery.
    await outbox.claim(limit: 10, lease: const Duration(minutes: 2), eagerGrace: Duration.zero);
    expect((await relay().runOnce()).valueOrNull!.claimed, 0);
    clock.advance(const Duration(minutes: 2));
    expect((await relay().runOnce()).valueOrNull!.delivered, 1);
    expect(contexts.single.attempt, 2);
  });

  test('the relay waits for eagerGrace before it claims an eager entry', () async {
    await outbox.append([_envelope('a', eager: true)]);
    expect((await relay().runOnce()).valueOrNull!.claimed, 0);
    clock.advance(const Duration(seconds: 30));
    expect((await relay().runOnce()).valueOrNull!.delivered, 1);
  });

  test('if the claim fails, or its work does not begin, runOnce gives Fail', () async {
    outbox.failNext(Issues.single(const Unavailable()));
    expect(await relay().runOnce(), isFail(hasIssue(code: 'cadence.unavailable')));
    work.failNextBegin();
    expect(await relay().runOnce(), isFail(hasIssue(code: 'cadence.unavailable')));
    expect(work.log, ['begin#1', 'rollback#1', 'begin failed']);
  });

  group('OutboxRelay.of', () {
    test('uses the root, the work, the outbox and the effects of the app', () async {
      final app = App.build<String, String>(
        routes: const [],
        root: 'deps',
        work: work,
        outbox: (_) => outbox,
        effects: effects(),
      ).valueOrNull!;
      await outbox.append([_envelope('a')]);
      final relay = OutboxRelay.of(app, clock: clock).valueOrNull!;
      expect((await relay.runOnce()).valueOrNull!.delivered, 1);
      expect(handled, ['prd_a deps']);
    });

    test('fails for an app with no outbox and no work', () {
      final app = App.build<String, String>(routes: const [], root: 'deps').valueOrNull!;
      expect(
        OutboxRelay.of(app),
        isFail(
          allOf(hasIssue(code: 'cadence.required', pointer: '/settings/outbox'), hasIssue(pointer: '/settings/work')),
        ),
      );
    });
  });
}
