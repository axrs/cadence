/// Tests the admin routes of the shop: the metrics and the health check.
///
/// The tests call `App.handle` with a raw request, the same as a runtime.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_sql/cadence_sql.dart';
import 'package:postgres/postgres.dart' as pg;
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

/// Sends a `GET` of [target] to the [app] as the catalog admin, and gives the raw response.
Future<RawResponse> _get(App<ShopRoot, ShopDeps> app, String target) async => (await app.handle(
  RawRequest(
    method: HttpMethod.get,
    uri: Uri.parse(target),
    headers: Headers.of({'authorization': 'Bearer local-admin'}),
    body: RequestBody.empty(),
    meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
  ),
)).response;

/// Decodes the JSON body of the [response].
Map<String, Object?> _json(RawResponse response) =>
    jsonDecode(utf8.decode(response.body.bytes!)) as Map<String, Object?>;

/// Builds the app of the [root] with the [metrics], the local staff and no log output.
App<ShopRoot, ShopDeps> _app(ShopRoot root, MetricRegistry metrics) => buildShopApp(
  root,
  auth: StaffAuthenticator.local(),
  metrics: metrics,
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
).valueOrNull!;

void main() {
  group('after two requests of GetProduct', () {
    late App<ShopRoot, ShopDeps> app;
    setUp(() async {
      app = _app((await localRoot()).valueOrNull!, MetricRegistry());
      await _get(app, '/products/prd_1');
      await _get(app, '/products/prd_1');
    });

    test('/_admin/health gives 200 with the check of the database', () async {
      final health = await _get(app, '/_admin/health');
      expect(health.status, 200);
      expect((_json(health)['checks']! as Map).keys, ['database']);
    });

    test('/_admin/metrics shows the request count and the p99 of the response times', () async {
      final timers = _json(await _get(app, '/_admin/metrics?filter=http.'))['timers']! as Map<String, Object?>;
      final timer =
          timers['http.server.request.duration{method=GET,route=/products/:productId,status=2xx,version=1}']!
              as Map<String, Object?>;
      expect(timer['count'], 2);
      expect(timer['p99'], isA<double>());
    });

    test('/_admin/metrics shows no timer of the admin routes', () async {
      final timers = _json(await _get(app, '/_admin/metrics?filter=http.'))['timers']! as Map<String, Object?>;
      expect(timers.keys.where((name) => name.contains('/_admin/')), isEmpty);
    });

    test('/_admin/info gives the name of the service', () async {
      expect(_json(await _get(app, '/_admin/info'))['name'], 'shop_service');
    });
  });

  test('/_admin/health gives 503 when the database check fails', () async {
    // No database listens on port 1, so the check cannot begin a transaction.
    final pool = PgPool.endpoint(
      pg.Endpoint(host: 'localhost', port: 1, database: 'shop'),
      sslMode: pg.SslMode.disable,
      acquireTimeout: const Duration(seconds: 2),
    );
    addTearDown(pool.close);
    final root = ShopRoot.postgres(
      pool: pool,
      events: LogEventBus(write: (_) {}),
    );
    final app = _app(root, MetricRegistry());

    final health = await _get(app, '/_admin/health');
    expect(health.status, 503);
    final [issue] = (_json(health)['issues']! as List<Object?>).cast<Map<String, Object?>>();
    expect(issue['code'], 'cadence.health_check_failed');
    expect((issue['params']! as Map)['check'], 'database');
    expect((await _get(app, '/_admin/ping')).status, 200, reason: 'liveness does not need the database');
  });
}
