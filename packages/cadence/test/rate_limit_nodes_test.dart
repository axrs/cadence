import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

final t0 = DateTime.utc(2026, 12, 8, 10);
const minute = Duration(minutes: 1);

Checked<String> _nothing(RequestReader r) => r.build(() => '');

Checked<String> _readLogin(ObjectReader r) {
  final email = r.required('email', const TextRule());
  return r.build(() => email());
}

Checked<String> _email(RequestReader r) {
  final email = r.body(const ObjectRule(_readLogin));
  return r.build(() => email());
}

String? emailOf(RequestParts parts) => switch (parts.body?.data) {
  {'email': final String email} => email.toLowerCase(),
  _ => null,
};

Endpoint<String> get(String path, {Authentication auth = Authentication.none, List<RateLimit> limits = const []}) =>
    Endpoint<String>(
      name: 'Get${path.substring(1)}',
      method: HttpMethod.get,
      path: path,
      incoming: const RequestContract<String>(name: 'IncomingNothing', read: _nothing),
      authentication: auth,
      responses: const {204: ResponseSpec.empty()},
      rateLimits: limits,
    );

const login = Endpoint<String>(
  name: 'Login',
  method: HttpMethod.post,
  path: '/sessions',
  incoming: RequestContract<String>(name: 'IncomingLogin', read: _email, body: BodyRule.required),
  authentication: Authentication.none,
  idempotency: Idempotency.notApplicable(reason: 'a login'),
  responses: {204: ResponseSpec.empty()},
  rateLimits: [RateLimit.byRequest('per-email', emailOf, 2, per: Duration(minutes: 15))],
);

final class _Handler extends ActionHandler<String> {
  const _Handler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => const Reply.noContent();
}

/// Reads the subject from `x-user` and the tenant from `x-tenant`. With no `x-user`, the caller is anonymous.
final class _HeaderAuth implements Authenticator<String> {
  const _HeaderAuth();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, String dependencies) async => switch (request.header('x-user')) {
    null => const Anonymous(),
    'bad' => Refused(Issues.single(const AuthenticationInvalid('bad'))),
    final user => Authenticated(
      Identity(subject: user, issuer: 'test', kind: CredentialKind.user, tenant: request.header('x-tenant')),
    ),
  };
}

/// Counts the requests that reach the interceptors.
final class _Count implements Interceptor<String> {
  var calls = 0;

  @override
  Future<RawResponse> intercept(Exchange<String> exchange, Next<String> next) {
    calls++;
    return next(exchange);
  }
}

/// A store that always fails.
final class _BrokenStore implements RateLimitStore {
  @override
  Future<Checked<RateLimitDecision>> consume(List<RateLimitCheck> checks, {required DateTime now}) async =>
      Fail(Issues.single(const Unavailable()));
}

final class Fixture {
  Fixture(List<Endpoint<String>> endpoints, RateLimits limits) : logs = [] {
    app = App.build<String, String>(
      routes: [for (final endpoint in endpoints) Route.of(endpoint, (_) => const _Handler())],
      root: 'root',
      work: const UnitOfWork.none(reason: 'a test'),
      authenticator: const _HeaderAuth(),
      rateLimits: limits,
      interceptors: [counter],
      observability: Observability(logs: LogPolicy.json(write: logs.add)),
    ).valueOrNull!;
  }

  late final App<String, String> app;
  final List<String> logs;
  final counter = _Count();

  Future<MkResponse> send(
    MkRequest request, {
    String? ip = '203.0.113.7',
    Map<String, String> headers = const {},
  }) async {
    var made = request;
    for (final MapEntry(:key, :value) in headers.entries) {
      made = made.header(key, value);
    }
    final raw = made.toRaw(codecs: app.codecs, versions: app.versions).valueOrNull!;
    final withIp = RawRequest(
      method: raw.method,
      uri: raw.uri,
      headers: raw.headers,
      body: raw.body,
      meta: RequestMeta(requestId: raw.meta.requestId, source: 'test', clientIp: ip),
    );
    return MkResponse.read(await app.handle(withIp));
  }

  Future<List<int>> statuses(
    int count,
    MkRequest Function() request, {
    String? ip = '203.0.113.7',
    Map<String, String> headers = const {},
  }) async => [
    for (var i = 0; i < count; i++) (await send(request(), ip: ip, headers: headers)).status,
  ];
}

void main() {
  late MkClock clock;
  setUp(() => clock = MkClock(t0));

  test(
    'a limit by IP refuses before the interceptors, with a 429 that names the policy, until the window ends',
    () async {
      final f = Fixture([
        get(
          '/a',
          limits: const [RateLimit.perIp(2, per: minute, name: 'per-ip')],
        ),
      ], RateLimits(clock: clock));
      expect(await f.statuses(2, () => MkRequest.get('/a')), [204, 204]);
      final refused = await f.send(MkRequest.get('/a'));
      expect(refused, hasStatus(429));
      expect(
        refused,
        hasIssue(
          code: 'cadence.rate_limited',
          params: {'policy': 'per-ip', 'limit': 2, 'window': 'PT60S', 'retryAfter': 90},
        ),
      );
      expect(
        refused.trace.steps.whereType<NodeVisited>().map((step) => step.node),
        containsAllInOrder([Node.isMethodAllowed, Node.isRateLimited]),
      );
      expect(f.counter.calls, 2, reason: 'the refused request did not reach the interceptors');
      expect(
        (await f.send(MkRequest.get('/a'), ip: '198.51.100.1')).status,
        204,
        reason: 'another IP has its own count',
      );
      // The sliding window gives weight to the previous window, so the wait is 90 seconds.
      clock.advance(const Duration(seconds: 90));
      expect((await f.send(MkRequest.get('/a'))).status, 204);
    },
  );

  test('a default limit counts across all endpoints; a limit of one endpoint counts for that endpoint only', () async {
    final f = Fixture(
      [
        get(
          '/a',
          limits: const [RateLimit.perIp(1, per: minute, name: 'own')],
        ),
        get(
          '/b',
          limits: const [RateLimit.perIp(1, per: minute, name: 'own')],
        ),
        get('/health', limits: const [RateLimit.exempt(reason: 'health checks')]),
        get('/c'),
      ],
      RateLimits(
        clock: clock,
        defaults: const [RateLimit.perIp(3, per: minute, name: 'shared')],
      ),
    );
    expect((await f.send(MkRequest.get('/a'))).status, 204);
    expect((await f.send(MkRequest.get('/b'))).status, 204, reason: 'own is counted for each endpoint');
    expect(await f.send(MkRequest.get('/a')), hasIssue(params: containsPair('policy', 'own')));
    expect(await f.statuses(5, () => MkRequest.get('/health')), [204, 204, 204, 204, 204]);
    expect((await f.send(MkRequest.get('/c'))).status, 204, reason: 'shared counted /a, /b and /c');
    expect(await f.send(MkRequest.get('/c')), hasIssue(params: containsPair('policy', 'shared')));
  });

  test('a limit by subject counts each caller, and falls back to the IP for an anonymous caller', () async {
    final f = Fixture([
      get(
        '/me',
        auth: Authentication.optional,
        limits: const [RateLimit.perSubject(1, per: minute, name: 'per-subject')],
      ),
    ], RateLimits(clock: clock));
    expect(await f.statuses(2, () => MkRequest.get('/me'), headers: {'x-user': 'sam'}), [204, 429]);
    expect(await f.statuses(2, () => MkRequest.get('/me'), headers: {'x-user': 'kim'}), [204, 429]);
    expect(await f.statuses(2, () => MkRequest.get('/me')), [204, 429]);
    expect(await f.statuses(1, () => MkRequest.get('/me'), ip: '198.51.100.1'), [204]);
  });

  test('a quota by tenant gives quota_exceeded with the time that it starts again', () async {
    clock = MkClock(DateTime.utc(2026, 12, 31, 12));
    final f = Fixture([
      get(
        '/reports',
        auth: Authentication.required,
        limits: const [
          RateLimit.perTenant(1, every: CalendarWindow.month, name: 'monthly', kind: LimitKind.quota),
        ],
      ),
    ], RateLimits(clock: clock));
    final headers = {'x-user': 'sam', 'x-tenant': 't1'};
    expect((await f.send(MkRequest.get('/reports'), headers: headers)).status, 204);
    expect(
      await f.send(MkRequest.get('/reports'), headers: headers),
      hasIssue(
        code: 'cadence.quota_exceeded',
        params: {'policy': 'monthly', 'limit': 1, 'resetsAt': '2027-01-01T00:00:00.000Z'},
      ),
    );
    expect((await f.send(MkRequest.get('/reports'), headers: {'x-user': 'kim', 'x-tenant': 't2'})).status, 204);
  });

  test('a limit by request reads a field of the body, so the attempts for one account are counted', () async {
    final f = Fixture([login], RateLimits(clock: clock));
    MkRequest attempt(String email) => MkRequest.post('/sessions', data: {'email': email});
    expect((await f.send(attempt('sam@example.com'))).status, 204);
    expect((await f.send(attempt('Sam@Example.com'), ip: '198.51.100.1')).status, 204);
    expect(await f.send(attempt('SAM@example.com')), hasIssue(params: containsPair('policy', 'per-email')));
    expect((await f.send(attempt('kim@example.com'))).status, 204);
  });

  test('the hooks of the app give the key of byContext and the size of a limit', () async {
    final f = Fixture(
      [
        get(
          '/teams',
          auth: Authentication.required,
          limits: const [
            RateLimit.byContext('per-team', LimitHook('team'), 100, per: minute, sizedBy: LimitHook('plan')),
          ],
        ),
      ],
      RateLimits(
        clock: clock,
        hooks: {
          'team': RateLimitHook.key((ctx) => ctx.identity?.tenant),
          'plan': RateLimitHook.size((ctx) => ctx.identity?.subject == 'pro' ? 3 : null),
        },
      ),
    );
    expect(await f.statuses(4, () => MkRequest.get('/teams'), headers: {'x-user': 'pro', 'x-tenant': 'red'}), [
      204,
      204,
      204,
      429,
    ]);
    expect(await f.statuses(2, () => MkRequest.get('/teams'), headers: {'x-user': 'sam', 'x-tenant': 'blue'}), [
      204,
      204,
    ]);
  });

  test('a limit by API key id reads the id with apiKeyIdOf, before the key is verified', () async {
    final f = Fixture(
      [
        get(
          '/keys',
          auth: Authentication.required,
          limits: const [RateLimit.perApiKeyId(1, per: minute, name: 'per-key')],
        ),
      ],
      RateLimits(clock: clock, apiKeyIdOf: (request) => request.header('x-key-id')),
    );
    expect(await f.statuses(2, () => MkRequest.get('/keys'), headers: {'x-user': 'bad', 'x-key-id': 'k1'}), [401, 429]);
    expect(await f.statuses(1, () => MkRequest.get('/keys'), headers: {'x-user': 'sam', 'x-key-id': 'k2'}), [204]);
  });

  test('a failed authentication still counts toward a limit by IP', () async {
    final f = Fixture([
      get(
        '/private',
        auth: Authentication.required,
        limits: const [RateLimit.perIp(2, per: minute, name: 'per-ip')],
      ),
    ], RateLimits(clock: clock));
    expect(await f.statuses(3, () => MkRequest.get('/private'), headers: {'x-user': 'bad'}), [401, 401, 429]);
  });

  test('if the store fails, allow lets the request through, deny gives 503, and local counts in memory', () async {
    Fixture failing(RateLimitFailure mode) => Fixture([
      get(
        '/a',
        limits: const [RateLimit.perIp(1, per: minute, name: 'per-ip')],
      ),
    ], RateLimits(clock: clock, store: _BrokenStore(), onStoreFailure: mode));
    final allow = failing(RateLimitFailure.allow);
    final allowed = await allow.send(MkRequest.get('/a'));
    expect(allowed.status, 204);
    expect(await allow.statuses(2, () => MkRequest.get('/a')), [204, 204]);
    expect(allow.logs.where((line) => line.contains('The rate limit store failed.')), hasLength(3));
    expect(await failing(RateLimitFailure.deny).send(MkRequest.get('/a')), hasStatus(503));
    expect(await failing(RateLimitFailure.local).statuses(2, () => MkRequest.get('/a')), [204, 429]);
  });

  test('a request with no client address, or limits that are off, is not counted, and the trace says so', () async {
    final f = Fixture([
      get(
        '/a',
        limits: const [RateLimit.perIp(1, per: minute, name: 'per-ip')],
      ),
    ], RateLimits(clock: clock));
    expect(await f.statuses(3, () => MkRequest.get('/a'), ip: null), [204, 204, 204]);
    final noIp = await f.send(MkRequest.get('/a'), ip: null);
    expect(
      noIp.trace.steps
          .whereType<NodeVisited>()
          .where((step) => step.node == Node.isRateLimited)
          .map((step) => step.answer),
      [Answer.skipped],
    );
    final off = Fixture([
      get(
        '/a',
        limits: const [RateLimit.perIp(1, per: minute, name: 'per-ip')],
      ),
    ], const RateLimits.none(reason: 'a test'));
    expect(await off.statuses(3, () => MkRequest.get('/a')), [204, 204, 204]);
    final untraced = await off.send(MkRequest.get('/a'));
    expect(untraced.trace.steps.whereType<NodeVisited>().map((step) => step.node), isNot(contains(Node.isRateLimited)));
  });
}
