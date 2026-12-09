import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

Checked<String> _nothing(RequestReader r) => r.build(() => '');

Endpoint<String> get(String path, {List<RateLimit> limits = const [], Authentication authentication = .none}) =>
    Endpoint<String>(
      name: 'Get${path.substring(1)}',
      method: HttpMethod.get,
      path: path,
      incoming: const RequestContract<String>(name: 'IncomingNothing', read: _nothing),
      authentication: authentication,
      responses: const {204: ResponseSpec.empty()},
      rateLimits: limits,
    );

final class _Handler extends ActionHandler<String> {
  const _Handler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => const Reply.noContent();
}

const perIp = RateLimit.perIp(2, per: Duration(minutes: 1), name: 'per-ip', algorithm: .fixedWindow);

MkApp<String> appWith(
  List<Endpoint<String>> endpoints, {
  MkRateLimits? rateLimits,
  MkAuthenticator<String>? authenticator,
}) => MkApp<String>(
  routes: [for (final endpoint in endpoints) Route.of(endpoint, (_) => const _Handler())],
  deps: 'deps',
  rateLimits: rateLimits,
  authenticator: authenticator,
);

/// Sends the [request] [count] times to [app], one after the other, and gives the statuses.
Future<List<int>> statuses(MkApp<String> app, int count, MkRequest request) async {
  final sent = <int>[];
  for (var i = 0; i < count; i++) {
    sent.add((await app.send(request)).status);
  }
  return sent;
}

void main() {
  test('the limits of the app count each MkRequest by its client address, and strict mode accepts the 429', () async {
    final app = appWith([get('/a')], rateLimits: MkRateLimits(defaults: const [perIp]));
    expect((await app.send(MkRequest.get('/a'))).status, 204);
    expect((await app.send(MkRequest.get('/a'))).status, 204);
    final refused = await app.send(MkRequest.get('/a'));
    expect(refused, hasIssue(code: 'cadence.rate_limited'));
    expect(refused.headers.first('retry-after'), '60');
    expect((await app.send(MkRequest.get('/a').from('198.51.100.9'))).status, 204);
    expectRateLimitHeaders(app);
  });

  group('a limit of 2 by IP', () {
    late MkApp<String> app;
    setUp(() async {
      app = appWith([
        get('/a', limits: const [perIp]),
      ]);
      expect(await statuses(app, 3, MkRequest.get('/a')), [204, 204, 429]);
    });

    test('the window uses the clock of the app', () async {
      app.clock.advance(const Duration(minutes: 1));
      expect(await app.send(MkRequest.get('/a')), hasStatus(204));
    });

    test('reset removes all counts', () async {
      app.rateLimits.reset();
      expect(await app.send(MkRequest.get('/a')), hasStatus(204));
    });
  });

  test('MkRateLimits.none turns off the limits of each endpoint', () async {
    final app = appWith([
      get('/a', limits: const [perIp]),
    ], rateLimits: MkRateLimits.none(reason: 'a test'));
    expect(await statuses(app, 4, MkRequest.get('/a')), List.filled(4, 204));
  });

  test('requests with no client address share one counter of a limit by IP', () async {
    final app = appWith([
      get('/a', limits: const [perIp]),
    ]);
    expect(await statuses(app, 4, MkRequest.get('/a').from(null)), contains(429));
  });

  test('expectRateLimitHeaders fails if the app sent no response for an endpoint with limits', () async {
    final app = appWith([
      get('/a'),
      get('/b', limits: const [perIp]),
    ]);
    await app.send(MkRequest.get('/a'));
    expect(() => expectRateLimitHeaders(app), throwsA(isA<TestFailure>()));
    await app.send(MkRequest.get('/b'));
    expectRateLimitHeaders(app);
  });

  test('expectRateLimitHeaders does not require the headers when the engine did not count the request', () async {
    final app = appWith(
      [
        get(
          '/a',
          authentication: .required,
          limits: const [RateLimit.perSubject(5, per: Duration(minutes: 1), name: 'per-subject')],
        ),
      ],
      authenticator: MkAuthenticator.anonymous(),
    );
    final denied = await app.send(MkRequest.get('/a'));
    expect(denied.status, 401);
    expect(denied.headers.first('ratelimit'), isNull);
    expectRateLimitHeaders(app);
  });
}
