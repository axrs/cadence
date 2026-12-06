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
    return f.build(() => ProductViewed(id.value));
  }

  static Object? _toData(ProductViewed e) => {'productId': e.productId};
}

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

const _view = Endpoint<String>.get(
  '/products/:id',
  name: 'ViewProduct',
  incoming: RequestContract<String>(name: 'IncomingViewProduct', read: _readId),
  authentication: .none,
  responses: {204: ResponseSpec.empty()},
);

/// Records `ProductViewed`. The id `missing` gives `404`, so the work rolls back. The id `bad` makes an event
/// that the contract refuses.
final class _View extends ActionHandler<String> {
  const _View();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    ctx.effects.analytics(ProductViewed(incoming == 'bad' ? '' : incoming));
    if (incoming == 'missing') return Reply.fail(NotFound('product', id: incoming));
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
      effects: EffectHandling(
        registry: EffectRegistry<List<String>>([
          EffectRoute.analytics<ProductViewed, List<String>>(
            ProductViewed.contract,
            sink: (lines) => AnalyticsSink.stdout(write: lines.add),
          ),
        ]),
      ),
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

/// The Data of the event that the outbox route of analytics sends.
const sentEvent = {
  'event': 'ProductViewed',
  'effectId': 'eff_1',
  'requestId': 'req_9',
  'recordedAt': '2026-01-01T00:00:00.000Z',
  'data': {'productId': 'prd_2'},
};

/// A union of a user with a personal email and a bot, with the discriminator `type`.
const discriminated = SchemaDescription(
  'union',
  constraints: {'discriminator': 'type'},
  children: {
    'user': SchemaDescription(
      'object',
      children: {
        'email': SchemaDescription('string', constraints: {'personal': true}),
      },
    ),
    'bot': SchemaDescription('object', children: {'email': SchemaDescription('string')}),
  },
);

/// A union of a user with a personal email and a team, with no discriminator.
const loose = SchemaDescription(
  'union',
  children: {
    'user': SchemaDescription(
      'object',
      children: {
        'email': SchemaDescription('string', constraints: {'personal': true}),
      },
    ),
    'team': SchemaDescription('object', children: {'name': SchemaDescription('string')}),
  },
);

/// An event `ProductViewed` with the [data].
AnalyticsEvent anEvent({Map<String, Object?> data = const {}}) => AnalyticsEvent(
  name: 'ProductViewed',
  data: data,
  effectId: const EffectId('eff_1'),
  requestId: const RequestId('req_1'),
  recordedAt: DateTime.utc(2026),
);

void main() {
  // The function `personalTests` declares the tests of the group.
  // ignore: avoid-empty-test-groups
  group('personal fields', personalTests);

  group('a request that commits', () {
    test('sends its event to the sink after the response', () async {
      final lines = <String>[];
      final handled = await _send(_app(lines), '/products/prd_1');

      expect(handled.response.status, 204);
      final line = jsonDecode(lines.single) as Map<String, Object?>;
      expect((line['event'], line['requestId']), ('ProductViewed', 'req_1'));
      expect(line['data'], {'productId': 'prd_1'});
    });

    test('gives the event the id of the effect and a UTC time', () async {
      final lines = <String>[];
      final handled = await _send(_app(lines), '/products/prd_1');

      final line = jsonDecode(lines.single) as Map<String, Object?>;
      expect(line['effectId'], handled.effects.single.record.effectId);
      expect(DateTime.parse(line['recordedAt']! as String).isUtc, isTrue);
      expect(handled.effects.single.status, EffectStatus.delivered);
    });
  });

  test('the effect metric names the type of the event', () async {
    final metrics = _KeepMetrics();
    final app = _app(<String>[], metrics: metrics);
    await _send(app, '/products/prd_1');
    final effects = metrics.metrics.where((m) => m.name == StandardMetrics.effects).map((m) => m.dimensions['type']);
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

  group('an outbox route of analytics', () {
    final sent = <AnalyticsEvent>[];
    final route = EffectRoute.analytics<ProductViewed, List<AnalyticsEvent>>(
      ProductViewed.contract,
      sink: (_) => _Keep(sent),
      delivery: .outbox,
    );
    const effect = Analytics(ProductViewed('prd_2'));
    setUp(sent.clear);

    test('accepts only an Analytics effect of its event, with the outbox delivery', () {
      expect(route.accepts(effect), isTrue);
      expect(route.accepts(const Analytics('text')), isFalse);
      expect(route.accepts(const ProductViewed('prd_2')), isFalse);
      expect(route.delivery, EffectDelivery.outbox);
    });

    test('keeps the Data of the event, and parses it again as an Analytics effect', () {
      final data = route.encode(effect).valueOrNull;
      expect(data, {'productId': 'prd_2'});
      expect(((route.decode(data).valueOrNull! as Analytics).event as ProductViewed).productId, 'prd_2');
    });

    test('refuses Data that the contract does not parse', () {
      expect(route.decode({'productId': ''}).isFail, isTrue);
    });

    test('sends the event with the fields of the effect context', () async {
      final ctx = EffectContext(
        effectId: const EffectId('eff_1'),
        type: 'ProductViewed',
        requestId: const RequestId('req_9'),
        recordedAt: DateTime.utc(2026),
      );
      expect(await route.handle(effect, ctx, sent), Checked.ok);
      expect(sent.single.toData(), sentEvent);
    });
  });

  test('the stdout sink returns a Fail if its writer throws', () async {
    final sink = AnalyticsSink.stdout(write: (_) => throw StateError('closed'));
    expect((await sink.send(anEvent())).isFail, isTrue);
  });

  test('the stdout sink writes timestamps and decimals as text', () async {
    final lines = <String>[];
    final timed = anEvent(
      data: {'at': DataTimestamp(DateTime.utc(2026, 12, 8)), 'price': DataDecimal(BigInt.from(1250), 2)},
    );
    expect(await AnalyticsSink.stdout(write: lines.add).send(timed), Checked.ok);
    expect(lines.single, allOf(contains('"at":"2026-12-08T00:00:00.000Z"'), contains('"price":"12.50"')));
  });

  test('the none sink drops the event', () async {
    expect(await const AnalyticsSink.none().send(anEvent()), Checked.ok);
  });

  test('Effects.analytics records an Analytics effect', () {
    final effects = Effects()..analytics(const ProductViewed('prd_3'));
    expect(effects.recorded.single, isA<Analytics>());
  });
}

final class _Keep implements AnalyticsSink {
  _Keep(this.sent);

  final List<AnalyticsEvent> sent;

  @override
  Future<Checked<void>> send(AnalyticsEvent event) async {
    sent.add(event);
    return Checked.ok;
  }
}

final class _KeepMetrics implements MetricExport {
  final metrics = <Metric>[];

  @override
  void record(Metric metric) => metrics.add(metric);
}

/// An event with a personal actor, and personal emails in a list.
final class Shared {
  const Shared(this.actor, this.emails);
  final String actor;
  final List<String> emails;

  static const contract = Contract<Shared>(name: 'Shared', schema: ObjectRule(_read), toData: _toData);

  static Checked<Shared> _read(ObjectReader f) {
    final actor = f.required('actor', const PersonalField(TextRule()));
    final emails = f.required('emails', const Many(PersonalField(TextRule())));
    return f.build(() => Shared(actor.value, emails.value));
  }

  static Object? _toData(Shared e) => {'actor': e.actor, 'emails': e.emails};
}

/// An event with a sensitive token. An analytics route must refuse it.
final class Paid {
  const Paid(this.token);
  final String token;

  static const contract = Contract<Paid>(name: 'Paid', schema: ObjectRule(_read), toData: _toData);

  static Checked<Paid> _read(ObjectReader f) {
    final token = f.required('token', const SensitiveField(TextRule()));
    return f.build(() => Paid(token.value));
  }

  static Object? _toData(Paid e) => {'token': e.token};
}

Future<AnalyticsEvent> _deliver(AnalyticsPolicy policy) async {
  final sent = <AnalyticsEvent>[];
  final route = EffectRoute.analytics<Shared, Object?>(Shared.contract, sink: (_) => _Keep(sent), policy: policy);
  final ctx = EffectContext(
    effectId: const EffectId('eff_1'),
    type: 'Shared',
    requestId: const RequestId('req_1'),
    recordedAt: DateTime.utc(2026),
  );
  await route.handle(const Analytics(Shared('usr_1', ['a@example.com', 'b@example.com'])), ctx, null);
  return sent.single;
}

void personalTests() {
  test('the default policy drops each personal field', () async {
    expect((await _deliver(const AnalyticsPolicy.drop())).data, {'emails': <Object?>[]});
  });

  test('pseudonymize gives the same pseudonym for the same value and key, and another for another key', () async {
    final first = (await _deliver(const AnalyticsPolicy.pseudonymize('key-1'))).data! as Map;
    final again = (await _deliver(const AnalyticsPolicy.pseudonymize('key-1'))).data! as Map;
    final other = (await _deliver(const AnalyticsPolicy.pseudonymize('key-2'))).data! as Map;
    expect(first, again);
    expect(first['actor'], allOf(startsWith('p_'), isNot(contains('usr_1'))));
    expect((first['emails'] as List).toSet(), hasLength(2));
    expect(other['actor'], isNot(first['actor']));
  });

  test('pseudonymize changes a personal timestamp or decimal, and does not throw', () {
    const policy = AnalyticsPolicy.pseudonymize('key-1');
    final born = policy.apply(const PersonalField(Timestamp()).describe(), DataTimestamp(DateTime.utc(1990)));
    final salary = policy.apply(const PersonalField(DecimalRule()).describe(), DataDecimal(BigInt.from(9100000), 2));
    expect([born, salary], everyElement(startsWith('p_')));
  });

  test('a personal key of a map is dropped or changed into a pseudonym', () {
    final description = const MapOf<int>(Integer(), key: PersonalField(Email())).describe();
    final counts = {'alice@example.com': 3};
    expect(const AnalyticsPolicy.drop().apply(description, counts), <Object?, Object?>{});
    final pseudonyms = const AnalyticsPolicy.pseudonymize('key-1').apply(description, counts)! as Map;
    expect(pseudonyms.keys.single, startsWith('p_'));
    expect(pseudonyms.values.single, 3);
  });

  group('a union with a discriminator', () {
    const policy = AnalyticsPolicy.drop();

    test('applies the variant of the user', () {
      expect(policy.apply(discriminated, {'type': 'user', 'email': 'a@example.com'}), {'type': 'user'});
    });

    test('applies the variant of the bot', () {
      expect(policy.apply(discriminated, {'type': 'bot', 'email': 'bot@example.com'}), {
        'type': 'bot',
        'email': 'bot@example.com',
      });
    });
  });

  test('a union with no discriminator applies each variant', () {
    const policy = AnalyticsPolicy.drop();
    expect(policy.apply(loose, {'email': 'a@example.com', 'name': 'ops'}), {'name': 'ops'});
  });

  test('App.build fails for an analytics event with a sensitive field', () {
    final built = App.build<Object?, Object?>(
      routes: const [],
      root: null,
      effects: EffectHandling(
        registry: EffectRegistry<Object?>([
          EffectRoute.analytics<Paid, Object?>(Paid.contract, sink: (_) => const AnalyticsSink.none()),
        ]),
      ),
      observability: Observability(logs: LogPolicy.json(write: (_) {})),
    );
    final issue = built.issuesOrNull!.where((issue) => issue.code == 'cadence.inconsistent').single;
    expect(issue.code, 'cadence.inconsistent');
    expect((issue.kind as Inconsistent).fields, ['Paid', 'token']);
    expect(AnalyticsPolicy.sensitivePaths(Paid.contract.describe()), ['token']);
  });
}
