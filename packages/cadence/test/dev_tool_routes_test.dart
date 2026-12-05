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

  test('the routes and the contracts are those of the API, not of the dev routes', () async {
    final routes = (_json(await _get(app, '/_cadence/api/routes', 'req_1'))! as Map<String, Object?>)['routes']!;
    expect([for (final route in routes as List<Object?>) (route! as Map<String, Object?>)['endpoint']], ['GetNote']);
    final contracts = _json(await _get(app, '/_cadence/api/contracts', 'req_2'))! as Map<String, Object?>;
    expect(contracts.keys, contains('GetNote'));
    expect(contracts.keys.where((name) => name.startsWith('GetDev')), isEmpty);
  });

  test('a dev route accepts only a request from this computer, and not from a page of another site', () async {
    Future<int> status(Map<String, String> values) async {
      final headers = Headers.of({for (final MapEntry(:key, :value) in values.entries) key: value});
      return (await _get(app, '/_cadence/api/routes', 'req_${values.hashCode}', headers: headers)).status;
    }

    for (final local in ['localhost', 'localhost:8080', '127.0.0.1:8080', '[::1]:8080', 'LOCALHOST']) {
      expect(await status({'host': local}), 200, reason: local);
    }
    expect(await status({}), 200, reason: 'a client that is not a browser can send no Host');
    expect(await status({'host': 'localhost:8080', 'origin': 'http://localhost:8080'}), 200);
    expect(await status({'host': 'localhost:8080', 'sec-fetch-site': 'same-origin'}), 200);
    final refused = [
      {'host': 'attacker.example:8080'},
      {'host': 'localhost.attacker.example'},
      {'host': 'localhost:8080', 'origin': 'https://attacker.example'},
      {'host': 'localhost:8080', 'origin': 'null'},
      {'host': 'localhost:8080', 'origin': 'http://localhost:9999'},
      {'host': 'localhost:8080', 'sec-fetch-site': 'cross-site'},
    ];
    for (final headers in refused) {
      expect(await status(headers), 403, reason: '$headers');
    }
  });

  test('a dev route refuses a client on the network that sends Host: localhost', () async {
    Future<int> status(String ip) async => (await _get(
      app,
      '/_cadence/api/routes',
      'req_$ip',
      headers: Headers.of({'host': 'localhost:8080'}),
      clientIp: ip,
    )).status;

    for (final ip in ['127.0.0.1', '127.1.2.3', '::1', '::ffff:127.0.0.1']) {
      expect(await status(ip), 200, reason: ip);
    }
    for (final ip in ['192.168.1.20', '172.17.0.1', '10.0.0.1', '::ffff:10.0.0.1', '2001:db8::1']) {
      expect(await status(ip), 403, reason: ip);
    }
  });

  test('the dev routes are hidden and dev-only', () {
    final dev = devToolRoutes(_api, traces: store);
    expect(
      [for (final route in dev) route.endpoint.name],
      [
        devRequestsEndpoint,
        devTraceEndpoint,
        devRoutesEndpoint,
        devContractsEndpoint,
      ],
    );
    expect(dev.every((route) => route.hidden && route.devOnly), isTrue);
    expect(_api.single.devOnly, isFalse);
  });

  test('App.build fails for each dev-only route when the environment is production', () {
    for (final environment in [Environment.production, Environment.fromRuntime]) {
      final issues = _build(store, environment).issuesOrNull!;
      final codes = {for (final issue in issues) (issue.code, issue.at.pointer)};
      expect(codes, hasLength(4), reason: '$environment');
      expect(issues.map((issue) => issue.kind), everyElement(isA<Inconsistent>()));
    }
  });
}
