import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/memory_work.dart' show get;

/// A business event for analytics.
final class ProductViewed {
  const ProductViewed(this.productId);
  final String productId;

  static const contract = Contract<ProductViewed>(name: 'ProductViewed', schema: ObjectRule(_read), toData: _toData);

  static Checked<ProductViewed> _read(ObjectReader f) {
    final id = f.required('productId', const TextRule(minLength: 1));
    return f.build(() => ProductViewed(id()));
  }

  static Object? _toData(ProductViewed e) => {'productId': e.productId};
}

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id());
}

const _view = Endpoint<String>.get(
  '/products/:id',
  name: 'ViewProduct',
  incoming: RequestContract<String>(name: 'IncomingViewProduct', read: _readId),
  authentication: Authentication.none,
  responses: {204: ResponseSpec.empty()},
);

/// Records `ProductViewed`. The id `missing` gives `404`, so the work rolls back. The id `bad` makes an event
/// that the contract refuses.
final class _View extends ActionHandler<String> {
  const _View();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    ctx.effects.analytics(ProductViewed(incoming == 'bad' ? '' : incoming));
    if (incoming == 'missing') return Reply.fail(NotFound('product', incoming));
    return const Reply.noContent();
  }
}

App<List<String>, List<String>> _app(List<String> lines, {MetricExport metrics = const MetricExport.none()}) =>
    App.build<List<String>, List<String>>(
      routes: [Route.of(_view, (_) => const _View())],
      root: lines,
      work: TransactionUnitOfWork<List<String>, List<String>, String>(
        begin: (_, _) async => const Pass('tx'),
        bind: (root, _, _) => root,
        commit: (_) async => Checked.ok,
        rollback: (_) async => Checked.ok,
      ),
      effects: EffectRegistry<List<String>>([
        EffectRoute.analytics<ProductViewed, List<String>>(
          ProductViewed.contract,
          sink: (lines) => AnalyticsSink.stdout(write: lines.add),
        ),
      ]),
      observability: Observability(
        logs: LogPolicy.json(write: (_) {}),
        metrics: metrics,
      ),
    ).valueOrNull!;

Future<Handled> _send(App<List<String>, List<String>> app, String path) async {
  final handled = await app.handle(get(path));
  await handled.afterResponse?.call();
  return handled;
}

void main() {
  test('a request that commits sends its event to the sink after the response', () async {
    final lines = <String>[];
    final handled = await _send(_app(lines), '/products/prd_1');
    expect(handled.response.status, 204);
    final line = jsonDecode(lines.single) as Map<String, Object?>;
    expect(line['event'], 'ProductViewed');
    expect(line['data'], {'productId': 'prd_1'});
    expect(line['requestId'], 'req_1');
    expect(line['effectId'], handled.effects.single.record.effectId);
    expect(DateTime.parse(line['recordedAt']! as String).isUtc, isTrue);
    expect(handled.effects.single.status, EffectStatus.delivered);
  });

  test('the effect metric names the type of the event', () async {
    final metrics = _KeepMetrics();
    final app = _app(<String>[], metrics: metrics);
    await _send(app, '/products/prd_1');
    final effects = [
      for (final m in metrics.metrics)
        if (m.name == StandardMetrics.effects) m.dimensions['type'],
    ];
    expect(effects, ['ProductViewed', 'ProductViewed']);
  });

  test('a request that rolls back sends no event', () async {
    final lines = <String>[];
    final handled = await _send(_app(lines), '/products/missing');
    expect(handled.response.status, 404);
    expect(lines, isEmpty);
  });

  test('an event that its contract refuses does not go to the sink', () async {
    final lines = <String>[];
    final handled = await _send(_app(lines), '/products/bad');
    expect(lines, isEmpty);
    expect(handled.effects.single.status, EffectStatus.failed);
  });

  test('an outbox route keeps the Data of the event, and parses it again as an Analytics effect', () async {
    final sent = <AnalyticsEvent>[];
    final route = EffectRoute.analytics<ProductViewed, List<AnalyticsEvent>>(
      ProductViewed.contract,
      sink: (_) => _Keep(sent),
      delivery: EffectDelivery.outbox,
    );
    const effect = Analytics(ProductViewed('prd_2'));
    expect(route.accepts(effect), isTrue);
    expect(route.accepts(const Analytics('text')), isFalse);
    expect(route.accepts(const ProductViewed('prd_2')), isFalse);
    expect(route.delivery, EffectDelivery.outbox);
    final data = route.encode(effect).valueOrNull;
    expect(data, {'productId': 'prd_2'});
    final parsed = route.decode(data).valueOrNull! as Analytics;
    expect((parsed.event as ProductViewed).productId, 'prd_2');
    expect(route.decode({'productId': ''}).isFail, isTrue);
    final ctx = EffectContext(
      effectId: 'eff_1',
      type: 'ProductViewed',
      requestId: 'req_9',
      recordedAt: DateTime.utc(2026),
    );
    expect(await route.handle(parsed, ctx, sent), Checked.ok);
    expect(sent.single.toData(), {
      'event': 'ProductViewed',
      'effectId': 'eff_1',
      'requestId': 'req_9',
      'recordedAt': '2026-01-01T00:00:00.000Z',
      'data': {'productId': 'prd_2'},
    });
  });

  test('the stdout sink returns a Fail if its writer throws, and the none sink drops the event', () async {
    final event = AnalyticsEvent(
      name: 'ProductViewed',
      data: const {},
      effectId: 'eff_1',
      requestId: 'req_1',
      recordedAt: DateTime.utc(2026),
    );
    expect((await AnalyticsSink.stdout(write: (_) => throw StateError('closed')).send(event)).isFail, isTrue);
    expect(await const AnalyticsSink.none().send(event), Checked.ok);
    final effects = Effects()..analytics(const ProductViewed('prd_3'));
    expect(effects.recorded.single, isA<Analytics>());
  });
}

final class _Keep extends AnalyticsSink {
  _Keep(this.sent);

  final List<AnalyticsEvent> sent;

  @override
  Future<Checked<void>> send(AnalyticsEvent event) async {
    sent.add(event);
    return Checked.ok;
  }
}

final class _KeepMetrics extends MetricExport {
  final metrics = <Metric>[];

  @override
  void record(Metric metric) => metrics.add(metric);
}
