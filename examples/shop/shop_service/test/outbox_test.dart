/// Tests the outbox of the shop: an event goes out only after a commit, one time, also after a failed publish.
///
/// The bus of this file fails a number of publishes, to show the relay.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

import 'support/shop_app.dart';

/// A valid body of `CreateProduct`.
const _desk = {
  'sku': 'DESK-01',
  'name': 'Standing desk',
  'price': {'amount': '349.00', 'currency': 'EUR'},
  'supplierId': '4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c',
};

/// A bus that fails the first [failures] publishes, and then writes each event to [published].
final class _FlakyBus implements EventBus {
  /// The number of publishes that fail before the next one passes.
  int failures = 0;

  /// The topic and the JSON data of each published event.
  final published = <String>[];

  @override
  Future<Checked<void>> publish(String topic, Object? data, {required String id}) async {
    if (failures > 0) {
      failures--;
      return Fail(Issues.single(const Unavailable()));
    }
    published.add('$topic ${jsonEncode(data)}');
    return Checked.ok;
  }
}

void main() {
  late _FlakyBus bus;
  late ShopRoot root;
  late App<ShopRoot, ShopDeps> app;

  setUp(() {
    bus = _FlakyBus();
    root = ShopRoot(
      database: MemoryDatabase(products: seedProducts),
      events: bus,
    );
    app = buildShopApp(
      root,
      auth: staffAuthenticator(),
      observability: Observability(logs: LogPolicy.json(write: (_) {})),
    ).valueOrNull!;
  });

  /// Sends the [request], and runs the work after the response, as the server does.
  Future<MkResponse> send(MkRequest request) async {
    final handled = await app.handle(request.toRaw(codecs: app.codecs).valueOrNull!);
    await handled.afterResponse?.call();
    return MkResponse.read(handled, codecs: app.codecs);
  }

  /// The type and the status of each entry of the outbox.
  List<(String, String)> entries() => [for (final e in root.database!.outbox.entries) (e.type, e.status)];

  test('a 201 adds ProductCreated to the outbox, and the engine publishes it after the response', () async {
    final res = await send(MkRequest.post('/products', data: _desk));
    expect(res, hasStatus(201));
    expect(res.effects.single, isRecordedEffect<ProductCreated>(status: EffectStatus.delivered));
    expect(bus.published, [
      'product.created {"productId":"prd_3","sku":"DESK-01","name":"Standing desk","status":"draft"}',
    ]);
    expect(entries(), [('ProductCreated', 'delivered')]);
  });

  test('a 409 adds no entry, and publishes no event', () async {
    final res = await send(MkRequest.post('/products', data: {..._desk, 'sku': 'LAMP-01'}));
    expect(res, allOf(hasStatus(409), hasNoEffects));
    expect(entries(), isEmpty);
    expect(bus.published, isEmpty);
  });

  test('an idempotent retry replays the 201, and publishes no second event', () async {
    MkRequest create() =>
        MkRequest.post('/products', data: _desk).idempotencyKey('4f9c2a3e-6b1d-4f0e-9d0a-2f5a7c1e8b11');
    expect(await send(create()), hasStatus(201));
    final retry = await send(create());
    expect(retry, allOf(hasStatus(201), hasHeader('idempotent-replayed', ['true']), hasNoEffects));
    expect(bus.published, hasLength(1));
    expect(entries(), hasLength(1));
  });

  group('if the publish fails', () {
    late MkResponse res;
    setUp(() async {
      bus.failures = 1;
      res = await send(MkRequest.post('/products', data: _desk));
    });

    test('the effect fails, and the entry stays pending', () {
      expect(res.effects.single.status, EffectStatus.failed);
      expect(entries(), [('ProductCreated', 'pending')]);
    });

    test('the relay publishes the entry later, one time', () async {
      final relay = OutboxRelay.of(app, eagerGrace: .zero).valueOrNull!;
      final report = (await relay.runOnce()).valueOrNull!;
      expect((report.claimed, report.delivered), (1, 1));
      expect(bus.published, hasLength(1));
      expect(entries(), [('ProductCreated', 'delivered')]);
      expect((await relay.runOnce()).valueOrNull!.claimed, 0);
    });
  });

  test('the relay waits for the eager grace before it claims an eager entry', () async {
    bus.failures = 1;
    await send(MkRequest.post('/products', data: _desk));
    final relay = OutboxRelay.of(app).valueOrNull!;
    expect((await relay.runOnce()).valueOrNull!.claimed, 0, reason: 'the default grace is 30 seconds');
  });

  group('InMemoryOutboxStore', () {
    EffectEnvelope envelope(String id, {String? key, int second = 0}) => EffectEnvelope(
      effectId: EffectId(id),
      type: 'ProductCreated',
      data: {'productId': id},
      eager: false,
      orderingKey: key,
      requestId: RequestId('req_$id'),
      endpoint: 'CreateProduct',
      recordedAt: DateTime.utc(2026).add(Duration(seconds: second)),
    );

    Future<Work<ShopDeps>> begin() async => (await shopWork.begin(root, requestId: 'req_1')).valueOrNull!;

    test('append is in the transaction: a rollback keeps no entry', () async {
      final dropped = await begin();
      await dropped.deps.outbox.append([envelope('a')]);
      await dropped.rollback();
      expect(entries(), isEmpty);
    });

    test('append is in the transaction: a commit keeps each entry, and refuses a repeated id', () async {
      final kept = await begin();
      await kept.deps.outbox.append([envelope('a'), envelope('b')]);
      expect(await kept.deps.outbox.append([envelope('a')]), isFail(hasIssue(code: 'cadence.conflict')));
      await kept.commit();
      expect(entries(), [('ProductCreated', 'pending'), ('ProductCreated', 'pending')]);
    });

    test('claim gives one entry of an ordering key at a time, and the entries of other keys', () async {
      final work = await begin();
      final outbox = work.deps.outbox;
      await outbox.append([envelope('a1', key: 'a'), envelope('a2', key: 'a', second: 1), envelope('b1', key: 'b')]);
      Future<List<String>> claim() async => (await outbox.claim(
        limit: 10,
        lease: .zero,
        eagerGrace: .zero,
      )).valueOrNull!.map((entry) => entry.envelope.effectId).toList();
      expect(await claim(), ['a1', 'b1']);
      await outbox.delivered(const EffectId('a1'));
      await outbox.dead(const EffectId('b1'), issues: Issues.single(const NotFound('product')));
      expect(await claim(), ['a2']);
      await work.commit();
      expect(root.database!.outbox.entries.map((e) => e.status), ['delivered', 'dead', 'claimed']);
    });
  });

  test('MkApp: CreateProduct records ProductCreated as an eager outbox effect', () async {
    final res = await shopApp().send(MkRequest.post('/products', data: _desk));
    expect(
      res.effects,
      orderedEquals([
        isRecordedEffect<ProductCreated>(
          delivery: EffectDelivery.outbox,
          eager: true,
          status: EffectStatus.delivered,
        ).having((e) => e.sku, 'sku', 'DESK-01'),
      ]),
    );
  });
}
