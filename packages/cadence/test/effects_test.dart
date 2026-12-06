import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence/src/effect/ulid.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

final class CachePurged {
  const CachePurged(this.path);
  final String path;
}

final class StockChanged {
  const StockChanged(this.sku);
  final String sku;
}

final class Deps {
  final List<String> purged = [];
}

final context = EffectContext(
  effectId: const EffectId('eff_1'),
  type: 'CachePurged',
  requestId: const RequestId('req_1'),
  recordedAt: _epoch,
);
final _epoch = DateTime.utc(2026);

void main() {
  group('ulid', () {
    test('has 26 characters of Crockford base 32', () {
      expect(ulid(), matches(RegExp(r'^[0-9A-HJKMNP-TV-Z]{26}$')));
    });

    test('encodes the time in the first 10 characters', () {
      expect(ulid(now: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true)).substring(0, 10), '0000000000');
      expect(ulid(now: DateTime.fromMillisecondsSinceEpoch(1469918176385, isUtc: true)).substring(0, 10), '01ARYZ6S41');
    });

    test('sorts by time', () {
      final early = ulid(now: DateTime.utc(2026));
      final late = ulid(now: DateTime.utc(2026, 1, 1, 0, 0, 1));
      expect(early.compareTo(late), lessThan(0));
    });

    test('is different for each call', () {
      expect(List.generate(100, (_) => ulid()).toSet(), hasLength(100));
    });

    test('uses the random source that you give', () {
      final now = DateTime.utc(2026);
      expect(ulid(now: now, random: Random(1)), ulid(now: now, random: Random(1)));
    });
  });

  group('Effects', () {
    test('keeps each effect with an id and a time, in the sequence of record', () {
      var count = 0;
      final effects = Effects(newId: () => 'eff_${++count}', clock: () => _epoch)
        ..record(const CachePurged('/a'))
        ..record(const StockChanged('MUG'));
      expect(effects.recorded.map((effect) => effect.runtimeType), [CachePurged, StockChanged]);
      expect(effects.records.map((record) => (record.effectId, record.recordedAt)), [
        ('eff_1', _epoch),
        ('eff_2', _epoch),
      ]);
    });

    test('gives a ULID to each effect by default', () {
      final effects = Effects()..record(const CachePurged('/a'));
      expect(effects.records.single.effectId, hasLength(26));
      expect(effects.records.single.recordedAt.isUtc, isTrue);
    });

    test('gives lists that do not change', () {
      final effects = Effects()..record(const CachePurged('/a'));
      expect(() => effects.recorded.add(1), throwsUnsupportedError);
      expect(effects.records, hasLength(1));
    });

    test('is in each RequestContext, empty at the start', () {
      final ctx = RequestContext(
        requestId: const RequestId('req_1'),
        endpoint: const Endpoint<Object?>(
          name: 'Example',
          method: HttpMethod.get,
          path: '/a',
          incoming: RequestContract<Object?>(name: 'IncomingExample', read: _readNothing),
          authentication: .none,
          responses: {},
        ),
      );
      expect(ctx.effects.recorded, isEmpty);
      ctx.effects.record(const CachePurged('/a'));
      expect(ctx.effects.recorded, hasLength(1));
    });
  });

  group('EffectRegistry', () {
    final purge = EffectRoute.afterCommit<CachePurged, Deps>(
      handle: (effect, ctx, deps) async {
        deps.purged.add('${effect.path} ${ctx.effectId}');
        return const Pass(null);
      },
    );
    final registry = EffectRegistry<Deps>([purge]);

    test('finds the route for the type of an effect', () {
      expect(registry.routeFor(const CachePurged('/a')), same(purge));
      expect(registry.routeFor(const StockChanged('MUG')), isNull);
      expect(const EffectRegistry<Deps>.none().routeFor(const CachePurged('/a')), isNull);
    });

    test('names the route by the type, or by the name that you give', () {
      expect((purge.name, purge.delivery), ('CachePurged', EffectDelivery.afterCommit));
      final named = EffectRoute.afterCommit<StockChanged, Deps>(
        name: 'stock.changed',
        handle: (_, _, _) async => const Pass(null),
      );
      expect(named.toString(), 'EffectRoute(stock.changed, afterCommit)');
    });

    test('calls the handler with the effect, the context and the dependencies', () async {
      final deps = Deps();
      final result = await purge.handle(const CachePurged('/a'), context, deps);
      expect(result, isA<Pass<void>>());
      expect(deps.purged, ['/a eff_1']);
    });

    test('keeps the routes in the sequence that the app gave, and the first route wins', () {
      final second = EffectRoute.afterCommit<CachePurged, Deps>(handle: (_, _, _) async => const Pass(null));
      final both = EffectRegistry<Deps>([purge, second]);
      expect(both.routes, [purge, second]);
      expect(both.routeFor(const CachePurged('/a')), same(purge));
    });
  });
}

Checked<Object?> _readNothing(RequestReader r) => r.build(() => null);
