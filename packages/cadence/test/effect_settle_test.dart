import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/memory_work.dart' show get;

final class Purged {
  const Purged(this.path);
  final String path;
}

final class Broken {
  const Broken();
}

final class NotRegistered {
  const NotRegistered();
}

/// The root of the process, and also the dependencies of each request and of the effect handlers.
final class Shop {
  final log = <String>[];
}

Checked<String> readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

/// Records effects. The id changes what it does:
///
/// - `ok`: records two `Purged` effects and gives a 204.
/// - `missing`: records a `Purged` effect and gives a 404.
/// - `unknown`: records `Purged`, `NotRegistered` and `NotRegistered`.
/// - `broken`: records `Broken`, then `Purged`.
final class PurgeHandler extends ActionHandler<String> {
  PurgeHandler(this.log);
  final List<String> log;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    log.add('handle $incoming');
    switch (incoming) {
      case 'ok':
        ctx.effects
          ..record(const Purged('/a'))
          ..record(const Purged('/b'));
      case 'missing':
        ctx.effects.record(const Purged('/a'));
        return Reply.fail(NotFound('page', id: incoming));
      case 'unknown':
        ctx.effects
          ..record(const Purged('/a'))
          // The test gives the same value more than one time.
          // ignore: avoid-duplicate-cascades
          ..record(const NotRegistered())
          // ignore: avoid-duplicate-cascades
          ..record(const NotRegistered());
      case 'broken':
        ctx.effects
          ..record(const Broken())
          ..record(const Purged('/c'));
    }
    return const Reply.noContent();
  }
}

const endpoint = Endpoint<String>(
  name: 'Purge',
  method: HttpMethod.get,
  path: '/purge/:id',
  incoming: RequestContract<String>(name: 'IncomingPurge', read: readId),
  authentication: .none,
  responses: {},
);

final registry = EffectRegistry<Shop>([
  EffectRoute.afterCommit<Purged, Shop>(
    handle: (effect, ctx, shop) async {
      shop.log.add('purge ${effect.path} (${ctx.type}, ${ctx.requestId})');
      ctx.logger.info('page.purged', fields: {'page': effect.path});
      return Checked.ok;
    },
  ),
  EffectRoute.afterCommit<Broken, Shop>(handle: (_, _, _) async => Fail(Issues.single(const Unavailable()))),
]);

/// An app with a unit of work. The work logs its commit and rollback in the log of the shop.
App<Shop, Shop> workApp(Shop shop, {List<String>? logs, CommitWhen? commitWhen}) => App.build<Shop, Shop>(
  routes: [Route.of(endpoint, (Shop shop) => PurgeHandler(shop.log))],
  root: shop,
  work: TransactionUnitOfWork<Shop, Shop, String>(
    begin: (shop, _) async => const Pass('tx'),
    bind: (shop, tx, work) => shop,
    commit: (tx) async {
      shop.log.add('commit');
      return Checked.ok;
    },
    rollback: (tx) async {
      shop.log.add('rollback');
      return Checked.ok;
    },
  ),
  commitWhen: commitWhen,
  effects: EffectHandling(registry: registry),
  observability: Observability(logs: LogPolicy.json(write: logs?.add ?? (_) {}, summary: false)),
).valueOrNull!;

/// An app with `UnitOfWork.none`.
App<Shop, Shop> noWorkApp(Shop shop) => App.build<Shop, Shop>(
  routes: [Route.of(endpoint, (Shop shop) => PurgeHandler(shop.log))],
  root: shop,
  work: const UnitOfWork.none(reason: 'a test of the effects'),
  effects: EffectHandling(registry: registry),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
).valueOrNull!;

List<Object?> notes(DecisionTrace trace, String key) => [
  for (final step in trace.steps)
    if (step case NoteRecorded(key: final found, :final value) when found == key) value,
];

/// Handles [path], then runs the after-response work, as an adapter does.
Future<Handled> send(App<Shop, Shop> app, String path) async {
  final handled = await app.handle(get(path));
  await handled.afterResponse?.call();
  return handled;
}

Answer? settled(DecisionTrace trace) => [
  for (final step in trace.steps)
    if (step case NodeVisited(node: Node.settle, :final answer)) answer,
].lastOrNull;

/// Answers with the response of the engine, with the header `x-replaced`.
final class Replace implements Interceptor<Shop> {
  const Replace();

  @override
  Future<RawResponse> intercept(Exchange<Shop> exchange, Next<Shop> next) async {
    final response = await next(exchange);
    return RawResponse(status: response.status, headers: response.headers.add('x-replaced', 'yes'));
  }
}

/// A HEAD request to `/purge/ok`.
final headPurge = RawRequest(
  method: HttpMethod.head,
  uri: Uri.parse('/purge/ok'),
  headers: const Headers.empty(),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

/// Builds an app with a HEAD route that purges pages, with no unit of work.
App<Shop, Shop> headApp(Shop shop) => App.build<Shop, Shop>(
  routes: [
    Route.of(
      const Endpoint<String>(
        name: 'HeadPurge',
        method: HttpMethod.head,
        path: '/purge/:id',
        incoming: RequestContract<String>(name: 'IncomingHeadPurge', read: readId),
        authentication: .none,
        responses: {},
      ),
      (Shop shop) => PurgeHandler(shop.log),
    ),
  ],
  root: shop,
  work: const UnitOfWork.none(reason: 'a test of the effects'),
  effects: EffectHandling(registry: registry),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
).valueOrNull!;

void main() {
  group('with a unit of work', () {
    test('a 2xx commits before the effects', () async {
      final shop = Shop();
      final handled = await workApp(shop).handle(get('/purge/ok'));
      expect(handled.response.status, 204);
      expect(shop.log, ['handle ok', 'commit']);
      expect(notes(handled.trace, 'effects.delivered'), [2]);
    });

    test('a 2xx gives after-response work that delivers each effect in sequence', () async {
      final shop = Shop();
      final handled = await workApp(shop).handle(get('/purge/ok'));
      await handled.afterResponse!();
      expect(shop.log, ['handle ok', 'commit', 'purge /a (Purged, req_1)', 'purge /b (Purged, req_1)']);
      expect(settled(handled.trace), Answer.yes);
      expect(notes(handled.trace, 'effects.discarded'), isEmpty);
    });

    test('a 4xx rolls back and discards the effects', () async {
      final shop = Shop();
      final handled = await workApp(shop).handle(get('/purge/missing'));
      expect(handled.response.status, 404);
      expect(handled.afterResponse, isNull);
      expect(shop.log, ['handle missing', 'rollback']);
      expect(notes(handled.trace, 'effects.discarded'), [1]);
      expect(settled(handled.trace), Answer.no);
    });

    test('a route that commits on a 4xx delivers its effects', () async {
      final shop = Shop();
      await send(workApp(shop, commitWhen: Commit.always()), '/purge/missing');
      expect(shop.log, ['handle missing', 'commit', 'purge /a (Purged, req_1)']);
    });

    test('an effect with no route gives a 500, rolls back and delivers nothing', () async {
      final shop = Shop();
      final handled = await workApp(shop).handle(get('/purge/unknown'));
      expect((handled.response.status, handled.afterResponse), (500, null));
      expect(shop.log, ['handle unknown', 'rollback']);
      expect(settled(handled.trace), Answer.fail);
    });

    test('an effect with no route gives the issue UnregisteredEffect at settle', () async {
      final handled = await workApp(Shop()).handle(get('/purge/unknown'));
      final issues = handled.trace.steps.expand(
        (step) => switch (step) {
          NodeVisited(node: Node.settle, :final issues?) => issues,
          _ => const <Issue>[],
        },
      );
      expect(issues.map((issue) => issue.kind), [isA<UnregisteredEffect>()]);
      expect(issues.single.code, 'cadence.unregistered_effect');
    });

    test('a failed effect is logged and dropped, and the next effect still runs', () async {
      final shop = Shop();
      final logs = <String>[];
      final handled = await send(workApp(shop, logs: logs), '/purge/broken');
      expect(handled.response.status, 204);
      expect(shop.log, ['handle broken', 'commit', 'purge /c (Purged, req_1)']);
      expect(
        logs.where((line) => line.contains('"level":"error"')).single,
        allOf(contains('"type":"Broken"'), contains('cadence.unavailable')),
      );
    });
  });

  group('with UnitOfWork.none', () {
    test('the commit policy still decides: a 2xx delivers the effects', () async {
      final shop = Shop();
      final handled = await send(noWorkApp(shop), '/purge/ok');
      expect(shop.log, ['handle ok', 'purge /a (Purged, req_1)', 'purge /b (Purged, req_1)']);
      expect(notes(handled.trace, 'settle.policy'), ['app']);
      expect(settled(handled.trace), isNull);
    });

    test('a 4xx discards the effects', () async {
      final shop = Shop();
      final handled = await send(noWorkApp(shop), '/purge/missing');
      expect(shop.log, ['handle missing']);
      expect(notes(handled.trace, 'effects.discarded'), [1]);
    });

    test('an effect with no route gives a 500', () async {
      final handled = await noWorkApp(Shop()).handle(get('/purge/unknown'));
      expect(handled.response.status, 500);
      expect(settled(handled.trace), Answer.fail);
    });

    test('an effect handler that throws is logged and dropped', () async {
      final shop = Shop();
      final logs = <String>[];
      final app = App.build<Shop, Shop>(
        routes: [Route.of(endpoint, (Shop shop) => PurgeHandler(shop.log))],
        root: shop,
        work: const UnitOfWork.none(reason: 'a test of the effects'),
        effects: EffectHandling(
          registry: EffectRegistry<Shop>([
            EffectRoute.afterCommit<Purged, Shop>(handle: (_, _, _) => throw StateError('no cdn')),
          ]),
        ),
        observability: Observability(logs: LogPolicy.json(write: logs.add, summary: false)),
      ).valueOrNull!;
      final handled = await app.handle(get('/purge/ok'));
      expect(handled.response.status, 204);
      expect(logs, isEmpty);
      await handled.afterResponse!();
      expect(logs, hasLength(2));
      expect(logs.first, contains('no cdn'));
    });

    test('a request with no effects has no settle notes', () async {
      final handled = await noWorkApp(Shop()).handle(get('/purge/none'));
      expect((handled.response.status, handled.afterResponse), (204, null));
      expect(notes(handled.trace, 'settle.policy'), isEmpty);
    });
  });

  group('after the response', () {
    test('App.call returns first, then runs the work in a later event', () async {
      final shop = Shop();
      final response = await workApp(shop).call(get('/purge/ok'));
      expect(response.status, 204);
      expect(shop.log, ['handle ok', 'commit']);
      await Future<void>.delayed(.zero);
      expect(shop.log, hasLength(4));
    });

    test('an interceptor that replaces the response keeps the work', () async {
      final shop = Shop();
      final app = App.build<Shop, Shop>(
        routes: [Route.of(endpoint, (Shop shop) => PurgeHandler(shop.log))],
        root: shop,
        work: const UnitOfWork.none(reason: 'a test of the effects'),
        effects: EffectHandling(registry: registry),
        interceptors: const [Replace()],
        observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
      ).valueOrNull!;
      final handled = await send(app, '/purge/ok');
      expect((handled.response.status, handled.response.headers.first('x-replaced')), (204, 'yes'));
      expect(shop.log, contains('purge /b (Purged, req_1)'));
    });

    test('a HEAD keeps the work', () async {
      final handled = await headApp(Shop()).handle(headPurge);
      expect(handled.afterResponse, isNotNull);
    });
  });

  test('App.build fails if the effect handlers cannot get a D outside the work', () {
    final built = App.build<Object, Shop>(
      routes: [],
      root: Object(),
      work: TransactionUnitOfWork<Object, Shop, String>(
        begin: (_, _) async => const Pass('tx'),
        bind: (_, _, _) => Shop(),
        commit: (_) async => Checked.ok,
        rollback: (_) async => Checked.ok,
      ),
      effects: EffectHandling(registry: registry),
    );
    final issue = built.issuesOrNull!.single;
    expect((issue.code, issue.at.pointer), ('cadence.required', '/settings/unbound'));
  });

  test('App.build accepts the unbound function of the work for the effect handlers', () {
    final built = App.build<Object, Shop>(
      routes: [],
      root: Object(),
      work: TransactionUnitOfWork<Object, Shop, String>(
        begin: (_, _) async => const Pass('tx'),
        bind: (_, _, _) => Shop(),
        commit: (_) async => Checked.ok,
        rollback: (_) async => Checked.ok,
        unbound: (_) => Shop(),
      ),
      effects: EffectHandling(registry: registry),
    );
    expect(built, isA<Pass<App<Object, Shop>>>());
  });
}
