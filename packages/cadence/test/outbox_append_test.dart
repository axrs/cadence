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

/// An effect that goes after the commit.
final class Purged {
  const Purged(this.path);
  final String path;
}

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

/// Records effects. The id changes what it does:
///
/// - `missing`: records `ProductCreated` and gives `404`.
/// - `bad`: records a `ProductCreated` with an empty id, which the contract refuses.
/// - Else: records `ProductCreated` with the id and `Purged`, and gives `204`.
final class _Create extends ActionHandler<String> {
  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    switch (incoming) {
      case 'missing':
        ctx.effects.record(const ProductCreated('prd_9'));
        return Reply.fail(NotFound('product', id: incoming));
      case 'bad':
        ctx.effects.record(const ProductCreated(''));
      default:
        ctx.effects
          ..record(ProductCreated(incoming))
          ..record(Purged('/products/$incoming'));
    }
    return const Reply.noContent();
  }
}

/// Records two `ProductCreated` effects: the id and `prd_2`.
final class _CreateTwo extends ActionHandler<String> {
  const _CreateTwo();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    ctx.effects
      ..record(ProductCreated(incoming))
      ..record(const ProductCreated('prd_2'));
    return const Reply.noContent();
  }
}

Endpoint<String> _endpoint({String name = 'CreateProduct', Duration? timeout}) => Endpoint<String>(
  name: name,
  timeouts: Timeouts(request: timeout),
  method: HttpMethod.post,
  path: '/${name.toLowerCase()}/:id',
  incoming: const RequestContract<String>(name: 'IncomingCreate', read: _readId),
  authentication: .optional,
  idempotency: const Idempotency.notApplicable(reason: 'a test'),
  responses: const {204: ResponseSpec.empty()},
  issues: {NotFound.info},
);

/// The effect handlers write to this log.
final _handled = <String>[];

final _effects = EffectRegistry<String>([
  EffectRoute.outbox<ProductCreated, String>(
    ProductCreated.contract,
    handle: (e, ctx, _) async {
      _handled.add('created ${e.productId}');
      return Checked.ok;
    },
    eager: true,
    orderingKey: (e) => e.productId,
  ),
  EffectRoute.afterCommit<Purged, String>(
    handle: (e, ctx, _) async {
      _handled.add('purged ${e.path}');
      return Checked.ok;
    },
  ),
]);

/// An afterCommit route that records each purge.
final _purge = EffectRoute.afterCommit<Purged, String>(
  handle: (e, ctx, _) async {
    _handled.add('purged ${e.path}');
    return Checked.ok;
  },
);

/// An afterCommit route that does nothing.
final _ignorePurge = EffectRoute.afterCommit<Purged, String>(handle: (e, ctx, _) async => Checked.ok);

/// The effects with an outbox route that is not eager.
final _notEager = EffectRegistry<String>([
  EffectRoute.outbox<ProductCreated, String>(
    ProductCreated.contract,
    handle: (e, ctx, _) async {
      _handled.add('created ${e.productId}');
      return Checked.ok;
    },
  ),
  _ignorePurge,
]);

/// The effects with an eager outbox route that fails.
final _failing = EffectRegistry<String>([
  EffectRoute.outbox<ProductCreated, String>(
    ProductCreated.contract,
    handle: (e, ctx, _) async => Fail(Issues.single(const Unavailable())),
    eager: true,
  ),
  _ignorePurge,
]);

/// The effects with an eager outbox route that takes 150 ms for `prd_1`.
final _slow = EffectRegistry<String>([
  EffectRoute.outbox<ProductCreated, String>(
    ProductCreated.contract,
    handle: (e, ctx, _) async {
      if (e.productId == 'prd_1') await Future<void>.delayed(const Duration(milliseconds: 150));
      _handled.add('created ${e.productId}');
      return Checked.ok;
    },
    eager: true,
  ),
]);

/// The effects with an eager outbox route after which the [outbox] does not record the delivery.
EffectRegistry<String> _refusedBy(FakeOutboxStore outbox) => EffectRegistry<String>([
  EffectRoute.outbox<ProductCreated, String>(
    ProductCreated.contract,
    handle: (e, ctx, _) async {
      // The next call to the store is the call that records the delivery.
      outbox.failNext(Issues.single(const Unavailable()));
      return Checked.ok;
    },
    eager: true,
  ),
  _purge,
]);

void main() {
  late MkClock clock;
  late FakeOutboxStore outbox;
  late FakeUnitOfWork<String> work;

  setUp(() {
    _handled.clear();
    clock = MkClock(DateTime.utc(2026, 12, 8, 10));
    outbox = FakeOutboxStore(clock: clock);
    work = FakeUnitOfWork<String>();
  });

  MkApp<String> app({List<Route<Object?, String>>? routes}) => MkApp<String>(
    routes: routes ?? [Route<String, String>.of(_endpoint(), (_) => _Create())],
    deps: 'deps',
    work: work,
    effects: EffectHandling(registry: _effects, outbox: (_) => outbox),
    authenticator: MkAuthenticator<String>.as('usr_1', subject: 'usr_1'),
    strict: false,
  );

  MkApp<String> withRegistry(EffectRegistry<String> registry, {List<Route<Object?, String>>? routes}) => MkApp<String>(
    routes: routes ?? [Route<String, String>.of(_endpoint(), (_) => _Create())],
    deps: 'deps',
    work: work,
    effects: EffectHandling(registry: registry, outbox: (_) => outbox),
    strict: false,
  );

  test('a commit appends the outbox effects in the work, before the commit', () async {
    final res = await app().send(MkRequest.post('/createproduct/prd_1'));
    expect(res, hasStatus(204));
    expect(outbox.log.first, startsWith('append ProductCreated '));
    expect(work.log.take(2), ['begin#1', 'commit#1']);
    expect(res.trace, allOf(hasNote('effects.appended', 1), hasNote('effects.delivered', 1)));
  });

  group('after the response', () {
    test(
      'an eager effect gets its own work, which records it as delivered; then the afterCommit effect runs',
      () async {
        final res = await app().send(MkRequest.post('/createproduct/prd_1'));
        expect(res.trace, hasNote('effects.eager', 1));
        final effectId = outbox.records.single.envelope.effectId;
        expect(outbox.log, ['append ProductCreated $effectId', 'delivered $effectId']);
        expect(outbox.withStatus(.delivered), hasLength(1));
        expect(work.log, ['begin#1', 'commit#1', 'begin#2', 'commit#2']);
        expect(_handled, ['created prd_1', 'purged /products/prd_1']);
      },
    );

    test('the engine does not dispatch an outbox effect that is not eager', () async {
      final res = await withRegistry(_notEager).send(MkRequest.post('/createproduct/prd_1'));
      expect(res.trace, isNot(hasNote('effects.eager')));
      expect(work.log, ['begin#1', 'commit#1']);
      expect(outbox.pending, hasLength(1));
      expect(_handled, isEmpty, reason: 'the relay delivers the effect');
    });

    test('the response goes before the eager dispatch', () async {
      final deferred = MkApp<String>(
        routes: [Route<String, String>.of(_endpoint(), (_) => _Create())],
        deps: 'deps',
        work: work,
        effects: EffectHandling(registry: _effects, outbox: (_) => outbox),
        strict: false,
        afterResponse: .deferred,
      );
      expect(await deferred.send(MkRequest.post('/createproduct/prd_1')), hasStatus(204));
      expect(outbox.pending, hasLength(1));
      expect(_handled, isEmpty);
      await deferred.settle();
      expect(outbox.pending, isEmpty);
      expect(_handled, hasLength(2));
    });

    group('if the eager handler fails', () {
      test('the work of the dispatch rolls back, and the entry stays pending for the relay', () async {
        expect(await withRegistry(_failing).send(MkRequest.post('/createproduct/prd_1')), hasStatus(204));
        expect(work.log, ['begin#1', 'commit#1', 'begin#2', 'rollback#2']);
        expect(outbox.pending, hasLength(1));
      });

      test('the engine logs the issue', () async {
        final mk = withRegistry(_failing);
        await mk.send(MkRequest.post('/createproduct/prd_1'));
        expect(
          mk.logs.where((record) => record.line.contains('eager effect')).single.line,
          contains('cadence.unavailable'),
        );
      });
    });

    group('after the deadline of the request', () {
      MkApp<String> slow() => withRegistry(
        _slow,
        routes: [
          Route<String, String>.of(_endpoint(timeout: const Duration(milliseconds: 100)), (_) => const _CreateTwo()),
        ],
      );

      test('the next eager effect does not start and stays pending', () async {
        expect(await slow().send(MkRequest.post('/createproduct/prd_1')), hasStatus(204));
        expect(_handled, ['created prd_1']);
        expect(outbox.pending.single.envelope.data, {'productId': 'prd_2'});
      });

      test('the engine logs the effect that stays pending', () async {
        final mk = slow();
        await mk.send(MkRequest.post('/createproduct/prd_1'));
        expect(
          mk.logs.where((record) => record.line.contains('deadline passed')).single.line,
          contains(outbox.pending.single.envelope.effectId),
        );
      });
    });

    test('if the outbox does not record the delivery, the work rolls back, and the entry stays pending', () async {
      final mk = withRegistry(_refusedBy(outbox));
      expect(await mk.send(MkRequest.post('/createproduct/prd_1')), hasStatus(204));
      expect(work.log, ['begin#1', 'commit#1', 'begin#2', 'rollback#2']);
      expect(outbox.pending, hasLength(1));
      expect(_handled, ['purged /products/prd_1'], reason: 'the afterCommit effect still runs');
    });

    test('if the work of the dispatch does not begin, the entry stays pending', () async {
      final deferred = MkApp<String>(
        routes: [Route<String, String>.of(_endpoint(), (_) => _Create())],
        deps: 'deps',
        work: work,
        effects: EffectHandling(registry: _effects, outbox: (_) => outbox),
        strict: false,
        afterResponse: .deferred,
      );
      expect(await deferred.send(MkRequest.post('/createproduct/prd_1')), hasStatus(204));
      work.failNextBegin();
      await deferred.settle();
      expect(work.log, ['begin#1', 'commit#1', 'begin failed']);
      expect(outbox.pending, hasLength(1));
      expect(_handled, ['purged /products/prd_1']);
      expect(deferred.logs.where((record) => record.line.contains('eager effect')), hasLength(1));
    });
  });

  test('the envelope has the Data of the contract and the facts of the request', () async {
    final res = await app().send(MkRequest.post('/createproduct/prd_1'));
    final envelope = outbox.records.single.envelope;
    expect(envelope.type, 'ProductCreated');
    expect(envelope.data, {'productId': 'prd_1'});
    expect((envelope.eager, envelope.orderingKey), (true, 'prd_1'));
    expect((envelope.requestId, envelope.endpoint, envelope.subject), (res.trace.requestId, 'CreateProduct', 'usr_1'));
    expect(envelope.effectId, hasLength(26), reason: 'a ULID');
  });

  test('a rollback appends nothing, and the trace tells that the effects were discarded', () async {
    final res = await app().send(MkRequest.post('/createproduct/missing'));
    expect(res, hasStatus(404));
    expect(outbox.records, isEmpty);
    expect(work.log, ['begin#1', 'rollback#1']);
    expect(res.trace, hasNote('effects.discarded', 1));
  });

  test('an effect that its contract refuses is a 500, and the work rolls back', () async {
    final res = await app().send(MkRequest.post('/createproduct/bad'));
    expect(res, hasStatus(500));
    expect(res.trace, haltedAt(.settle));
    expect(outbox.records, isEmpty);
    expect(work.log, ['begin#1', 'rollback#1']);
  });

  test('if the append fails, the response is 500, the work rolls back, and no effect goes out', () async {
    outbox.failNext(Issues.single(const Unavailable()));
    final res = await app().send(MkRequest.post('/createproduct/prd_1'));
    expect(res, hasStatus(500));
    expect(work.log, ['begin#1', 'rollback#1']);
    expect(_handled, isEmpty);
  });

  test('a route with no work that records an outbox effect is a 500', () async {
    final noWork = Route<String, String>.of(
      _endpoint(name: 'Export'),
      (_) => _Create(),
      work: const WorkOptions(scope: .none),
    );
    final res = await MkApp<String>(
      routes: [noWork],
      deps: 'deps',
      work: FakeUnitOfWork<String>(),
      effects: EffectHandling(registry: _effects, outbox: (_) => outbox),
      strict: false,
    ).send(MkRequest.post('/export/prd_1'));
    expect(res, hasStatus(500));
    expect(outbox.records, isEmpty);
    expect(_handled, isEmpty);
  });

  group('App.build', () {
    List<(String, String?)> issuesOf({bool store = true, bool hasWork = true}) => [
      for (final issue
          in App.build<String, String>(
                routes: [Route<String, String>.of(_endpoint(), (_) => _Create())],
                root: 'root',
                work: hasWork ? FakeUnitOfWork<String>() : const UnitOfWork.none(reason: 'a test'),
                effects: EffectHandling(registry: _effects, outbox: store ? (_) => FakeOutboxStore() : null),
              ).issuesOrNull ??
              const <Issue>[])
        (issue.code, issue.pointer),
    ];

    test('accepts an outbox route with a work and a store', () {
      expect(issuesOf(), isEmpty);
    });

    test('fails for an outbox route with no store, or with no work', () {
      expect(issuesOf(store: false), [('cadence.required', '/settings/effects.outbox')]);
      expect(issuesOf(hasWork: false), [('cadence.inconsistent', '/settings/work')]);
    });
  });
}
