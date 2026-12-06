import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

final class _Missing extends ActionHandler<String> {
  const _Missing();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => Reply.fail(const NotFound('note'));
}

final _api = <Route<Object?, String>>[
  Route.of(
    const Endpoint<String>.get(
      '/notes/:id',
      name: 'GetNote',
      incoming: RequestContract<String>(name: 'IncomingGetNote', read: _readId),
      authentication: .none,
      responses: {204: ResponseSpec.empty()},
      issues: {NotFound.info},
    ),
    (_) => const _Missing(),
  ),
];

Checked<App<String, String>> _build(TraceStore store, Environment environment) => App.build<String, String>(
  routes: [
    ..._api,
    ...devToolRoutes(_api, traces: store),
  ],
  root: 'root',
  work: const UnitOfWork.none(reason: 'no store'),
  security: SecurityPolicy.strict(environment: environment),
  observability: Observability(
    logs: LogPolicy.json(write: (_) {}),
    traces: TracePolicy(store: store, keep: TraceSampling.all()),
  ),
);

Future<RawResponse> _get(
  App<String, String> app,
  String target,
  String requestId, {
  Headers headers = const Headers.empty(),
  String? clientIp,
}) async {
  final handled = await app.handle(
    RawRequest(
      method: HttpMethod.get,
      uri: Uri.parse(target),
      headers: headers,
      body: RequestBody.empty(),
      meta: RequestMeta(requestId: RequestId(requestId), source: 'test', clientIp: clientIp),
    ),
  );
  await handled.afterResponse?.call();
  return handled.response;
}

Object? _json(RawResponse response) => jsonDecode(utf8.decode(response.body.bytes!));

void main() {
  late RingBufferTraceStore store;
  late App<String, String> app;

  setUp(() {
    store = RingBufferTraceStore();
    app = _build(store, .local).valueOrNull!;
  });

  test('the request list gives a summary of each kept trace, the newest first', () async {
    expect((await _get(app, '/notes/n_1', 'req_1')).status, 404);
    expect((await _get(app, '/notes/n_2', 'req_2')).status, 404);
    final response = await _get(app, '/_cadence/api/requests?limit=1', 'req_3');
    expect((response.status, response.body.contentType), (200, 'application/json'));
    final requests = (_json(response)! as Map<String, Object?>)['requests']! as List<Object?>;
    final summary = requests.single! as Map<String, Object?>;
    expect(summary.keys, containsAll(['requestId', 'startedAt', 'duration', 'status', 'terminalNode']));
    expect((summary['requestId'], summary['endpoint'], summary['status']), ('req_2', 'GetNote', 404));
  });

  test('a trace gives the Data of the kept trace, and an unknown request id gives 404', () async {
    await _get(app, '/notes/n_1', 'req_1');
    final trace = _json(await _get(app, '/_cadence/api/traces/req_1', 'req_2'))! as Map<String, Object?>;
    expect((trace['requestId'], trace['status'], trace['endpoint']), ('req_1', 404, 'GetNote'));
    expect(trace['steps'], isNotEmpty);
    expect((await _get(app, '/_cadence/api/traces/req_9', 'req_3')).status, 404);
  });

  test('the routes are those of the API, not of the dev routes', () async {
    final routes = (_json(await _get(app, '/_cadence/api/routes', 'req_1'))! as Map<String, Object?>)['routes']!;
    expect((routes as List<Object?>).map((route) => (route! as Map<String, Object?>)['endpoint']), ['GetNote']);
  });

  test('the contracts are those of the API, not of the dev routes', () async {
    final contracts = _json(await _get(app, '/_cadence/api/contracts', 'req_2'))! as Map<String, Object?>;
    expect(contracts.keys, contains('GetNote'));
    expect(contracts.keys.where((name) => name.startsWith('GetDev')), isEmpty);
  });

  group('a dev route', () {
    Future<int> status(Map<String, String> values) async =>
        (await _get(app, '/_cadence/api/routes', 'req_${values.hashCode}', headers: Headers.of(values))).status;

    for (final (name, headers) in [
      for (final host in ['localhost', 'localhost:8080', '127.0.0.1:8080', '[::1]:8080', 'LOCALHOST'])
        ('Host: $host', {'host': host}),
      ('no Host, from a client that is not a browser', <String, String>{}),
      ('an Origin of this computer', {'host': 'localhost:8080', 'origin': 'http://localhost:8080'}),
      ('Sec-Fetch-Site: same-origin', {'host': 'localhost:8080', 'sec-fetch-site': 'same-origin'}),
    ]) {
      test('accepts a request with $name', () async {
        expect(await status(headers), 200);
      });
    }

    for (final headers in [
      {'host': 'attacker.example:8080'},
      {'host': 'localhost.attacker.example'},
      {'host': 'localhost:8080', 'origin': 'https://attacker.example'},
      {'host': 'localhost:8080', 'origin': 'null'},
      {'host': 'localhost:8080', 'origin': 'http://localhost:9999'},
      {'host': 'localhost:8080', 'sec-fetch-site': 'cross-site'},
    ]) {
      test('refuses a request from another site, with $headers', () async {
        expect(await status(headers), 403);
      });
    }
  });

  group('a dev route with Host: localhost', () {
    Future<int> status(String ip) async => (await _get(
      app,
      '/_cadence/api/routes',
      'req_$ip',
      headers: Headers.of({'host': 'localhost:8080'}),
      clientIp: ip,
    )).status;

    for (final ip in ['127.0.0.1', '127.1.2.3', '::1', '::ffff:127.0.0.1']) {
      test('accepts the client $ip on this computer', () async {
        expect(await status(ip), 200);
      });
    }

    for (final ip in ['192.168.1.20', '172.17.0.1', '10.0.0.1', '::ffff:10.0.0.1', '2001:db8::1']) {
      test('refuses the client $ip on the network', () async {
        expect(await status(ip), 403);
      });
    }
  });

  test('the dev routes are the requests, a trace, the routes and the contracts', () {
    expect(devToolRoutes(_api, traces: store).map((route) => route.endpoint.name), [
      devRequestsEndpoint,
      devTraceEndpoint,
      devRoutesEndpoint,
      devContractsEndpoint,
    ]);
  });

  test('the dev routes are hidden and dev-only, and the routes of the API are not dev-only', () {
    expect(devToolRoutes(_api, traces: store).every((route) => route.hidden && route.devOnly), isTrue);
    expect(_api.single.devOnly, isFalse);
  });

  for (final environment in [Environment.production, Environment.fromRuntime]) {
    test('App.build fails for each dev-only route in the environment $environment', () {
      final issues = _build(store, environment).issuesOrNull!;
      expect(issues.map((issue) => (issue.code, issue.at.pointer)).toSet(), hasLength(4));
      expect(issues.map((issue) => issue.kind), everyElement(isA<Inconsistent>()));
    });
  }
}
