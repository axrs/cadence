import 'dart:async';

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
    return f.build(() => ProductCreated(id.value));
  }

  static Object? _toData(ProductCreated e) => {'productId': e.productId};
}

final _start = DateTime.utc(2026, 12, 8, 10);
const _retry = RetryPolicy(
  maxAttempts: 3,
  backoff: Backoff.exponential(first: Duration(seconds: 30), max: Duration(minutes: 5), jitter: false),
);

EffectEnvelope _envelope(
  String id, {
  Object? data,
  String type = 'ProductCreated',
  bool eager = false,
  String? key,
  Duration after = .zero,
}) => EffectEnvelope(
  effectId: EffectId(id),
  type: type,
  data: data ?? {'productId': 'prd_$id'},
  eager: eager,
  requestId: RequestId('req_$id'),
  traceId: 'trace_$id',
  endpoint: 'CreateProduct',
  orderingKey: key,
  recordedAt: _start.add(after),
);

/// Runs the [relay] for the [count] of batches, then stops it, and gives the result of each batch.
Future<List<Checked<RelayReport>>> batches(OutboxRelay<String, String> relay, int count) async {
  final stop = Completer<void>();
  final results = <Checked<RelayReport>>[];
  await relay.runForever(
    idle: const Duration(milliseconds: 1),
    stop: stop.future,
    onBatch: (result) {
      results.add(result);
      if (results.length == count) stop.complete();
    },
  );
  return results;
}

void main() {
  late MkClock clock;
  late FakeOutboxStore outbox;
  late FakeUnitOfWork<String> work;
  late List<String> handled;
  late List<EffectContext> contexts;

  /// The handler fails with the issue for the products in this map.
  late Map<String, IssueKind> failing;

  setUp(() {
    clock = MkClock(_start);
    outbox = FakeOutboxStore(clock: clock);
    work = FakeUnitOfWork<String>();
    handled = [];
    contexts = [];
    failing = {};
  });

  EffectRegistry<String> effects({RetryPolicy? retry}) => EffectRegistry<String>([
    EffectRoute.outbox<ProductCreated, String>(
      ProductCreated.contract,
      retry: retry,
      handle: (e, ctx, deps) async {
        contexts.add(ctx);
        if (failing[e.productId] case final kind?) return Fail(Issues.single(kind));
        if (e.productId == 'prd_throws') throw StateError('boom');
        handled.add('${e.productId} $deps');
        return Checked.ok;
      },
    ),
  ]);

  OutboxRelay<String, String> relay({int batch = 50, RetryPolicy? routeRetry, OutboxStore? store}) =>
      OutboxRelay<String, String>(
        root: 'deps',
        work: work,
        outbox: (_) => store ?? outbox,
        effects: effects(retry: routeRetry),
        batch: batch,
        retry: _retry,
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

  group('a relay with a handler of 70 seconds', () {
    OutboxRelay<String, String> slow() => OutboxRelay<String, String>(
      root: 'deps',
      work: work,
      outbox: (_) => outbox,
      effects: EffectRegistry<String>([
        EffectRoute.outbox<ProductCreated, String>(
          ProductCreated.contract,
          handle: (e, ctx, deps) async {
            contexts.add(ctx);
            handled.add(e.productId);
            clock.advance(const Duration(seconds: 70));
            return Checked.ok;
          },
        ),
      ]),
      clock: clock,
    );

    setUp(() => outbox.append([_envelope('a'), _envelope('b'), _envelope('c')]));

    test('does not start an entry after the end of the lease of its claim', () async {
      final report = (await slow().runOnce()).valueOrNull!;
      expect(handled, ['prd_a', 'prd_b'], reason: 'the lease of 2 minutes ends before c');
      expect((report.claimed, report.delivered), (3, 2));
      expect(contexts.map((ctx) => ctx.deadline), everyElement(_start.add(const Duration(minutes: 2))));
    });

    test('delivers the rest in the next run, and each entry one time', () async {
      await slow().runOnce();
      final again = (await slow().runOnce()).valueOrNull!;
      expect((again.claimed, again.delivered), (1, 1));
      expect(handled, ['prd_a', 'prd_b', 'prd_c']);
    });
  });

  test('runOnce claims a maximum of batch entries', () async {
    await outbox.append([_envelope('a'), _envelope('b'), _envelope('c')]);
    expect((await relay(batch: 2).runOnce()).valueOrNull!.claimed, 2);
    expect((await relay(batch: 2).runOnce()).valueOrNull!.claimed, 1);
    expect((await relay(batch: 2).runOnce()).valueOrNull!.claimed, 0);
  });

  group('a failed delivery', () {
    Future<RelayReport> failOnce() async {
      failing = {'prd_a': const Unavailable()};
      await outbox.append([_envelope('a'), _envelope('b')]);
      return (await relay().runOnce()).valueOrNull!;
    }

    test('rolls back its work only', () async {
      final report = await failOnce();
      expect((report.claimed, report.delivered), (2, 1));
      expect(report.failures['a'], hasIssue(code: 'cadence.unavailable'));
      expect(work.log, ['begin#1', 'commit#1', 'begin#2', 'rollback#2', 'begin#3', 'commit#3', 'begin#4', 'commit#4']);
    });

    test('keeps the entry with its issues, for a retry', () async {
      final report = await failOnce();
      expect(outbox.log.skip(2), ['claim 2', 'retry_later a', 'delivered b']);
      expect(outbox.pending.single.issues, report.failures['a']);
    });

    test('is due again 30 seconds after the first attempt', () async {
      await failOnce();
      clock.advance(const Duration(seconds: 29));
      expect((await relay().runOnce()).valueOrNull!.claimed, 0);
      clock.advance(const Duration(seconds: 1));
      expect((await relay().runOnce()).valueOrNull!.failed, 1);
      expect(contexts.last.attempt, 2);
    });

    test('is due again 60 seconds after the second attempt', () async {
      await failOnce();
      clock.advance(const Duration(seconds: 30));
      await relay().runOnce();
      clock.advance(const Duration(seconds: 59));
      expect((await relay().runOnce()).valueOrNull!.claimed, 0);
      failing = {};
      clock.advance(const Duration(seconds: 1));
      expect((await relay().runOnce()).valueOrNull!.delivered, 1);
      expect(contexts.last.attempt, 3);
    });
  });

  test('a handler that throws is a failure with Unexpected, and the work rolls back', () async {
    await outbox.append([
      _envelope('throws', data: {'productId': 'prd_throws'}),
    ]);
    final report = (await relay().runOnce()).valueOrNull!;
    expect(report.failures['throws'], hasIssue(code: 'cadence.unexpected'));
    expect(work.log, ['begin#1', 'commit#1', 'begin#2', 'rollback#2', 'begin#3', 'commit#3']);
  });

  group('Data that the contract does not parse, and a type with no route', () {
    Future<RelayReport> runBad() async {
      await outbox.append([
        _envelope('bad', data: {'productId': ''}),
        _envelope('unknown', type: 'ProductDeleted'),
      ]);
      return (await relay().runOnce()).valueOrNull!;
    }

    test('are dead at once, with their issues', () async {
      final report = await runBad();
      expect(report.failures['bad'], hasIssue(code: 'cadence.contract_violation'));
      expect(report.failures['unknown'], hasIssue(code: 'cadence.unexpected'));
      expect(report.dead, {'bad', 'unknown'});
      expect(outbox.withStatus(.dead), hasLength(2));
    });

    test('start no delivery work', () async {
      await runBad();
      expect(handled, isEmpty);
      expect(work.log, ['begin#1', 'commit#1', 'begin#2', 'commit#2', 'begin#3', 'commit#3']);
    });
  });

  test('a failure that is not retryable is dead at once, with its issues', () async {
    failing = {'prd_a': const NotFound('product', id: 'prd_a')};
    await outbox.append([_envelope('a')]);
    final report = (await relay().runOnce()).valueOrNull!;
    expect(report.dead, {'a'});
    expect(outbox.withStatus(.dead).single.issues, hasIssue(code: 'cadence.not_found'));
    expect(outbox.log.last, 'dead a');
  });

  test('a retryable failure is dead after the last attempt of the retry policy', () async {
    failing = {'prd_a': const UpstreamFailed('events')};
    await outbox.append([_envelope('a')]);
    expect((await relay().runOnce()).valueOrNull!.dead, isEmpty);
    clock.advance(const Duration(seconds: 30));
    expect((await relay().runOnce()).valueOrNull!.dead, isEmpty);
    clock.advance(const Duration(seconds: 60));
    final last = (await relay().runOnce()).valueOrNull!;
    expect(contexts.last.attempt, 3);
    expect(last.dead, {'a'});
    expect(outbox.log.skip(1).where((line) => !line.startsWith('claim')), ['retry_later a', 'retry_later a', 'dead a']);
  });

  test('the retry policy of the route replaces the policy of the relay', () async {
    failing = {'prd_a': const Unavailable()};
    await outbox.append([_envelope('a')]);
    final report = (await relay(routeRetry: const RetryPolicy.none()).runOnce()).valueOrNull!;
    expect(report.dead, {'a'}, reason: 'the route allows one attempt');
  });

  test('an upstream that is unavailable is retryable', () async {
    failing = {'prd_a': const UpstreamUnavailable('events', retryAfter: Duration(seconds: 5))};
    await outbox.append([_envelope('a')]);
    expect((await relay().runOnce()).valueOrNull!.dead, isEmpty);
    expect(outbox.pending, hasLength(1));
  });

  test('a concurrent update is retryable', () async {
    failing = {'prd_a': const Conflict(reason: 'concurrent_update')};
    await outbox.append([_envelope('a')]);
    expect((await relay().runOnce()).valueOrNull!.dead, isEmpty);
    expect(outbox.pending, hasLength(1));
  });

  group('ordering keys', () {
    test('the relay delivers the entries of one key in sequence, and other keys do not wait', () async {
      failing = {'prd_a1': const Unavailable()};
      await outbox.append([
        _envelope('a1', key: 'a'),
        _envelope('a2', key: 'a', after: const Duration(seconds: 1)),
        _envelope('b1', key: 'b', after: const Duration(seconds: 2)),
      ]);
      clock.advance(const Duration(seconds: 2));
      final first = (await relay().runOnce()).valueOrNull!;
      expect((first.claimed, first.delivered), (2, 1), reason: 'a2 waits for a1');
      expect(handled, ['prd_b1 deps']);
      failing = {};
      clock.advance(const Duration(seconds: 30));
      expect((await relay().runOnce()).valueOrNull!.delivered, 1);
      expect((await relay().runOnce()).valueOrNull!.delivered, 1);
      expect(handled, ['prd_b1 deps', 'prd_a1 deps', 'prd_a2 deps']);
    });

    test('a dead entry does not stop the next entry of its key', () async {
      failing = {'prd_a1': const NotFound('product')};
      await outbox.append([_envelope('a1', key: 'a'), _envelope('a2', key: 'a', after: const Duration(seconds: 1))]);
      clock.advance(const Duration(seconds: 1));
      expect((await relay().runOnce()).valueOrNull!.dead, {'a1'});
      expect((await relay().runOnce()).valueOrNull!.delivered, 1);
    });

    test(
      'if a store gives two entries of one key and the first fails, the relay does not deliver the second',
      () async {
        failing = {'prd_a1': const Unavailable()};
        final store = _AllAtOnce([_envelope('a1', key: 'a'), _envelope('a2', key: 'a'), _envelope('b1', key: 'b')]);
        final report = (await relay(store: store).runOnce()).valueOrNull!;
        expect((report.claimed, report.delivered, report.failed), (3, 1, 1));
        expect(handled, ['prd_b1 deps']);
        expect(store.log, ['retry_later a1', 'delivered b1']);
      },
    );
  });

  group('runForever', () {
    test('runs batches until stop completes, and gives each result to onBatch', () async {
      await outbox.append([_envelope('a'), _envelope('b')]);
      final results = await batches(relay(batch: 1), 4);
      expect(results.map((result) => result.valueOrNull?.claimed), [1, 1, 0, 0]);
      expect(handled, hasLength(2));
    });

    test('continues after a failed claim', () async {
      await outbox.append([_envelope('a')]);
      outbox.failNext(Issues.single(const Unavailable()));
      final results = await batches(relay(), 2);
      expect(results.first, isFail());
      expect(results.last.valueOrNull!.delivered, 1);
    });
  });

  test('an entry of a relay that stopped is claimed again when its lease ends', () async {
    await outbox.append([_envelope('a')]);
    // Another relay claims the entry, and stops before the delivery.
    await outbox.claim(limit: 10, lease: const Duration(minutes: 2), eagerGrace: .zero);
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
        effects: EffectHandling(registry: effects(), outbox: (_) => outbox),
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
          allOf(
            hasIssue(code: 'cadence.required', pointer: '/settings/effects.outbox'),
            hasIssue(pointer: '/settings/work'),
          ),
        ),
      );
    });
  });
}

/// A store that gives each entry in one claim, with no sequence of the keys. It records the calls after the claim.
final class _AllAtOnce implements OutboxStore {
  _AllAtOnce(this._envelopes);

  final List<EffectEnvelope> _envelopes;
  final log = <String>[];

  @override
  Future<Checked<void>> append(List<EffectEnvelope> envelopes) async => Checked.ok;

  @override
  Future<Checked<List<OutboxEntry>>> claim({
    required int limit,
    required Duration lease,
    required Duration eagerGrace,
  }) async => Pass([for (final envelope in _envelopes) OutboxEntry(envelope, attempt: 1)]);

  @override
  Future<Checked<void>> delivered(String effectId, {int? attempt}) async {
    log.add('delivered $effectId');
    return Checked.ok;
  }

  @override
  Future<Checked<void>> retryLater(
    String effectId, {
    required DateTime at,
    required Issues issues,
    int? attempt,
  }) async {
    log.add('retry_later $effectId');
    return Checked.ok;
  }

  @override
  Future<Checked<void>> dead(String effectId, {required Issues issues, int? attempt}) async {
    log.add('dead $effectId');
    return Checked.ok;
  }
}
