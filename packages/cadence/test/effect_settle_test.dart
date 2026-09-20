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
  return r.build(() => id());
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
        return Reply.fail(NotFound('page', incoming));
      case 'unknown':
        ctx.effects
          ..record(const Purged('/a'))
          ..record(const NotRegistered())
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
  authentication: Authentication.none,
  responses: {},
);

final registry = EffectRegistry<Shop>([
  EffectRoute.afterCommit<Purged, Shop>(
    handle: (effect, ctx, shop) async {
      shop.log.add('purge ${effect.path} (${ctx.type}, ${ctx.requestId})');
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
    begin: (shop) async => const Pass('tx'),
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
  effects: registry,
  observability: Observability(logs: LogPolicy.json(write: logs?.add ?? (_) {}, summary: false)),
).valueOrNull!;

/// An app with `UnitOfWork.none`.
App<Shop, Shop> noWorkApp(Shop shop) => App.build<Shop, Shop>(
  routes: [Route.of(endpoint, (Shop shop) => PurgeHandler(shop.log))],
  root: shop,
  work: const UnitOfWork.none(reason: 'a test of the effects'),
  effects: registry,
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
).valueOrNull!;

List<Object?> notes(DecisionTrace trace, String key) => [
  for (final step in trace.steps)
    if (step case NoteRecorded(key: final found, :final value) when found == key) value,
];

Answer? settled(DecisionTrace trace) => [
  for (final step in trace.steps)
    if (step case NodeVisited(node: Node.settle, :final answer)) answer,
].lastOrNull;

void main() {
  group('with a unit of work', () {
    test('a 2xx commits, then delivers each effect in sequence', () async {
      final shop = Shop();
      final handled = await workApp(shop).handle(get('/purge/ok'));
      expect(handled.response.status, 204);
      expect(shop.log, [
        'handle ok',
        'commit',
        'purge /a (Purged, req_1)',
        'purge /b (Purged, req_1)',
      ]);
      expect(settled(handled.trace), Answer.yes);
      expect(notes(handled.trace, 'effects.discarded'), isEmpty);
    });

    test('a 4xx rolls back and discards the effects', () async {
      final shop = Shop();
      final handled = await workApp(shop).handle(get('/purge/missing'));
      expect(handled.response.status, 404);
      expect(shop.log, ['handle missing', 'rollback']);
      expect(notes(handled.trace, 'effects.discarded'), [1]);
      expect(settled(handled.trace), Answer.no);
    });

    test('a route that commits on a 4xx delivers its effects', () async {
      final shop = Shop();
      await workApp(shop, commitWhen: Commit.always()).handle(get('/purge/missing'));
      expect(shop.log, ['handle missing', 'commit', 'purge /a (Purged, req_1)']);
    });

    test('an effect with no route gives a 500, rolls back and delivers nothing', () async {
      final shop = Shop();
      final handled = await workApp(shop).handle(get('/purge/unknown'));
      expect(handled.response.status, 500);
      expect(shop.log, ['handle unknown', 'rollback']);
      expect(settled(handled.trace), Answer.fail);
      final issues = [
        for (final step in handled.trace.steps)
          if (step case NodeVisited(node: Node.settle, :final issues?)) ...issues,
      ];
      expect(issues.map((issue) => issue.kind), [isA<UnregisteredEffect>()]);
      expect(issues.single.code, 'cadence.unregistered_effect');
    });

    test('a failed effect is logged and dropped, and the next effect still runs', () async {
      final shop = Shop();
      final logs = <String>[];
      final handled = await workApp(shop, logs: logs).handle(get('/purge/broken'));
      expect(handled.response.status, 204);
      expect(shop.log, ['handle broken', 'commit', 'purge /c (Purged, req_1)']);
      expect(logs.single, allOf(contains('"type":"Broken"'), contains('cadence.unavailable')));
    });
  });

  group('with UnitOfWork.none', () {
    test('the commit policy still decides: a 2xx delivers the effects', () async {
      final shop = Shop();
      final handled = await noWorkApp(shop).handle(get('/purge/ok'));
      expect(shop.log, ['handle ok', 'purge /a (Purged, req_1)', 'purge /b (Purged, req_1)']);
      expect(notes(handled.trace, 'settle.policy'), ['app']);
      expect(settled(handled.trace), isNull);
    });

    test('a 4xx discards the effects', () async {
      final shop = Shop();
      final handled = await noWorkApp(shop).handle(get('/purge/missing'));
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
        effects: EffectRegistry<Shop>([
          EffectRoute.afterCommit<Purged, Shop>(handle: (_, _, _) => throw StateError('no cdn')),
        ]),
        observability: Observability(logs: LogPolicy.json(write: logs.add, summary: false)),
      ).valueOrNull!;
      final handled = await app.handle(get('/purge/ok'));
      expect(handled.response.status, 204);
      expect(logs, hasLength(2));
      expect(logs.first, contains('no cdn'));
    });

    test('a request with no effects has no settle notes', () async {
      final handled = await noWorkApp(Shop()).handle(get('/purge/none'));
      expect(handled.response.status, 204);
      expect(notes(handled.trace, 'settle.policy'), isEmpty);
    });
  });

  test('App.build fails if the effect handlers cannot get a D outside the work', () {
    final built = App.build<Object, Shop>(
      routes: [],
      root: Object(),
      work: TransactionUnitOfWork<Object, Shop, String>(
        begin: (_) async => const Pass('tx'),
        bind: (_, _, _) => Shop(),
        commit: (_) async => Checked.ok,
        rollback: (_) async => Checked.ok,
      ),
      effects: registry,
    );
    final issue = built.issuesOrNull!.single;
    expect((issue.code, issue.at.pointer), ('cadence.required', '/settings/unbound'));
  });

  test('App.build accepts the unbound function of the work for the effect handlers', () {
    final built = App.build<Object, Shop>(
      routes: [],
      root: Object(),
      work: TransactionUnitOfWork<Object, Shop, String>(
        begin: (_) async => const Pass('tx'),
        bind: (_, _, _) => Shop(),
        commit: (_) async => Checked.ok,
        rollback: (_) async => Checked.ok,
        unbound: (_) => Shop(),
      ),
      effects: registry,
    );
    expect(built, isA<Pass<App<Object, Shop>>>());
  });
}
