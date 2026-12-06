import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

Checked<String> _readId(RequestReader r) {
  final id = r.path('productId', const TextRule());
  return r.build(() => id.value);
}

final class _Empty extends ActionHandler<String> {
  const _Empty();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => const Reply.noContent();
}

final _getProduct = Route<Object?, String>.of(
  const Endpoint<String>.get(
    '/products/:productId',
    name: 'GetProduct',
    incoming: RequestContract<String>(name: 'IncomingGetProduct', read: _readId),
    authentication: .none,
    responses: {204: ResponseSpec.empty()},
  ),
  (_) => const _Empty(),
);

final class _Clock implements Clock {
  DateTime time = DateTime.utc(2026, 12, 8, 12);

  @override
  DateTime now() => time;
}

/// A unit of work whose begin and rollback give the results that the test sets.
TransactionUnitOfWork<String, String, String> _work({bool begins = true, bool rollsBack = true}) =>
    TransactionUnitOfWork(
      begin: (root, options) async => begins ? const Pass('tx') : Fail(Issues.single(const Unavailable())),
      bind: (root, transaction, work) => root,
      commit: (transaction) async => Checked.ok,
      rollback: (transaction) async => rollsBack ? Checked.ok : Fail(Issues.single(const Conflict(reason: 'gone'))),
    );

App<String, String> _app(
  List<Route<Object?, String>> routes, {
  MetricRegistry? registry,
  bool signedIn = false,
  Set<String> scopes = const {'cadence:admin'},
}) => App.build<String, String>(
  routes: [_getProduct, ...routes],
  root: 'root',
  work: const UnitOfWork.none(reason: 'test'),
  authenticator: signedIn ? MkAuthenticator<String>.as('ops', scopes: scopes) : MkAuthenticator<String>.anonymous(),
  observability: Observability(
    logs: LogPolicy.json(write: (_) {}),
    metrics: registry ?? const MetricExport.none(),
  ),
).valueOrNull!;

Future<RawResponse> _get(App<String, String> app, String target) async => (await app.handle(
  RawRequest(
    method: HttpMethod.get,
    uri: Uri.parse(target),
    headers: const Headers.empty(),
    body: RequestBody.empty(),
    meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
  ),
)).response;

Map<String, Object?> _json(RawResponse response) =>
    jsonDecode(utf8.decode(response.body.bytes!)) as Map<String, Object?>;

void main() {
  group('HealthCheck', () {
    late List<HealthResult> results;
    setUp(() async {
      results = await HealthCheck.runAll([
        HealthCheck('fine', () async => const Health.healthy(message: 'ok')),
        HealthCheck('throws', () async => throw StateError('down')),
        HealthCheck('late', () => Completer<Health>().future, timeout: const Duration(milliseconds: 10)),
      ]);
    });

    test('runAll gives a result for each check, in sequence', () {
      expect(results.map((result) => result.name), ['fine', 'throws', 'late']);
    });

    test('a check that throws, or that is late, is unhealthy', () {
      expect(results.map((result) => '${result.health}'), [
        'healthy: ok',
        'unhealthy: the check threw StateError',
        'unhealthy: the check did not finish in 10 ms',
      ]);
    });

    test('a result gives its health, its message and its duration as Data', () {
      expect(results.first.toData().keys, ['healthy', 'message', 'duration']);
    });

    test('work begins a work and rolls it back', () async {
      Future<String> run(TransactionUnitOfWork<String, String, String> work) async =>
          '${(await HealthCheck.work(work, 'root').run()).health}';
      expect(await run(_work()), 'healthy');
      expect(await run(_work(begins: false)), 'unhealthy: the work did not begin: cadence.unavailable');
      expect(await run(_work(rollsBack: false)), 'unhealthy: the rollback failed: cadence.conflict');
    });

    test('threshold is unhealthy when the count is more than the maximum', () async {
      Future<String> run(Checked<int> count) async =>
          '${(await HealthCheck.threshold('outbox_backlog', count: () async => count, max: 10).run()).health}';
      expect(await run(const Pass(10)), 'healthy: 10');
      expect(await run(const Pass(11)), 'unhealthy: 11 is more than 10');
      expect(await run(Fail(Issues.single(const Unavailable()))), 'unhealthy: the count failed: cadence.unavailable');
    });
  });

  group('adminRoutes', () {
    final clock = _Clock();
    var databaseUp = true;
    final checks = [
      HealthCheck('database', () async => databaseUp ? const Health.healthy() : const Health.unhealthy('no reply')),
      HealthCheck('cache', () async => const Health.healthy()),
    ];
    const info = AppInfo(name: 'shop', version: '1.4.0', apiVersions: ['1']);

    test('nothing is served unless the app adds the routes', () async {
      expect((await _get(_app(const []), '/_admin/ping')).status, 404);
    });

    for (final path in ['/_admin/health', '/_admin/metrics', '/_admin/info']) {
      test('$path is not served if the app leaves out its part', () async {
        final app = _app(adminRoutes<String>(open: AdminRoute.values.toSet()));
        expect((await _get(app, '/_admin/ping')).status, 200);
        expect((await _get(app, path)).status, 404);
      });
    }

    test('the routes require authentication, unless they are open', () async {
      final routes = adminRoutes<String>(checks: checks, info: info, open: {.ping, .health});
      final anonymous = _app(routes);
      expect((await _get(anonymous, '/_admin/ping')).status, 200);
      expect((await _get(anonymous, '/_admin/health')).status, 200);
      expect((await _get(anonymous, '/_admin/info')).status, 401);
      expect((await _get(_app(routes, signedIn: true), '/_admin/info')).status, 200);
      expect(routes.every((route) => route.hidden), isTrue);
    });

    test('a signed-in user without the scope cadence:admin gets 403 from a closed route', () async {
      final routes = adminRoutes<String>(info: info, open: {.ping});
      final user = _app(routes, signedIn: true, scopes: const {'orders:read'});
      expect((await _get(user, '/_admin/info')).status, 403);
      expect((await _get(user, '/_admin/ping')).status, 200);
      final custom = adminRoutes<String>(
        info: info,
        access: const Access(scopes: {'ops'}),
      );
      expect((await _get(_app(custom, signedIn: true, scopes: const {'ops'}), '/_admin/info')).status, 200);
    });

    test('ping gives pong, and info gives the uptime', () async {
      final app = _app(adminRoutes<String>(info: info, clock: clock, open: AdminRoute.values.toSet()));
      final ping = await _get(app, '/_admin/ping');
      expect(utf8.decode(ping.body.bytes!), 'pong');
      clock.time = clock.time.add(const Duration(minutes: 2));
      expect(_json(await _get(app, '/_admin/info')), {
        'name': 'shop',
        'version': '1.4.0',
        'apiVersions': ['1'],
        'started': '2026-12-08T12:00:00.000Z',
        'uptime': 120,
      });
    });

    group('health', () {
      late App<String, String> app;
      setUp(() => app = _app(adminRoutes<String>(checks: checks, open: {.health})));

      test('gives 200 with each result', () async {
        databaseUp = true;
        final healthy = await _get(app, '/_admin/health');
        expect(healthy.status, 200);
        expect(_json(healthy)['healthy'], isTrue);
        expect((_json(healthy)['checks']! as Map).keys, ['database', 'cache']);
      });

      test('gives 503 with an issue for each failed check', () async {
        databaseUp = false;
        final unhealthy = await _get(app, '/_admin/health');
        expect(unhealthy.status, 503);
        final [issue] = (_json(unhealthy)['issues']! as List<Object?>).cast<Map<String, Object?>>();
        expect(issue['code'], 'cadence.health_check_failed');
        expect(issue['params'], {'check': 'database', 'message': 'no reply'});
      });

      for (final (only, status) in [('cache', 200), ('queue', 404)]) {
        test('with only=$only gives $status', () async {
          databaseUp = false;
          expect((await _get(app, '/_admin/health?only=$only')).status, status);
        });
      }
    });

    test('metrics gives the registry, with a filter, and leaves out the admin routes', () async {
      final registry = MetricRegistry(random: Random(1));
      final app = _app(
        adminRoutes<String>(registry: registry, open: {.metrics}),
        registry: registry,
      );
      await _get(app, '/products/prd_1');
      await _get(app, '/_admin/metrics');

      final timers = _json(await _get(app, '/_admin/metrics?filter=http.'))['timers']! as Map;
      expect(timers.keys, ['http.server.request.duration{method=GET,route=/products/:productId,status=2xx,version=1}']);
      final all = _json(await _get(app, '/_admin/metrics?filter=http.&admin=true'))['timers']! as Map;
      expect(all.keys, contains('http.server.request.duration{method=GET,route=/_admin/metrics,status=2xx,version=1}'));
      final meters = _json(await _get(app, '/_admin/metrics?filter=http.'))['meters']! as Map;
      expect(meters, isEmpty);
    });
  });
}
