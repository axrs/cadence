import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

final t0 = DateTime.utc(2026, 12, 8, 10);
const minute = Duration(minutes: 1);

Checked<String> _nothing(RequestReader r) => r.build(() => '');

Checked<String> _readLogin(ObjectReader r) {
  final email = r.required('email', const TextRule());
  return r.build(() => email.value);
}

Checked<String> _email(RequestReader r) {
  final email = r.body(const ObjectRule(_readLogin));
  return r.build(() => email.value);
}

String? emailOf(RequestParts parts) => switch (parts.body?.data) {
  {'email': final String email} => email.toLowerCase(),
  _ => null,
};

Endpoint<String> get(String path, {Authentication auth = .none, List<RateLimit> limits = const []}) => Endpoint<String>(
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
  incoming: RequestContract<String>(name: 'IncomingLogin', read: _email, body: .required),
  authentication: .none,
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
///
/// If the request has `x-key-id`, the credential is an API key.
final class _HeaderAuth implements Authenticator<String> {
  const _HeaderAuth();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, String deps) async => switch (request.header('x-user')) {
    null => const Anonymous(),
    'bad' => Refused(Issues.single(const AuthenticationInvalid('bad'))),
    final user => Authenticated(
      Identity(
        subject: user,
        issuer: 'test',
        kind: request.header('x-key-id') == null ? .user : .apiKey,
        tenant: request.header('x-tenant'),
      ),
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
  // The function `headerTests` declares the tests of the group.
  // ignore: avoid-empty-test-groups
  group('the headers', headerTests);

  late MkClock clock;
  setUp(() => clock = MkClock(t0));

  group('a limit by IP of 2 in a minute', () {
    Fixture perIp() => Fixture([
      get(
        '/a',
        limits: const [RateLimit.perIp(2, per: minute, name: 'per-ip')],
      ),
    ], RateLimits(clock: clock));

    Future<MkResponse> third(Fixture f) async {
      await f.statuses(2, () => MkRequest.get('/a'));
      return f.send(MkRequest.get('/a'));
    }

    test('lets 2 requests pass', () async {
      expect(await perIp().statuses(2, () => MkRequest.get('/a')), [204, 204]);
    });

    test('refuses the third with a 429 that names the policy', () async {
      final refused = await third(perIp());

      expect(refused, hasStatus(429));
      expect(
        refused,
        hasIssue(
          code: 'cadence.rate_limited',
          params: {'policy': 'per-ip', 'limit': 2, 'window': 'PT60S', 'retryAfter': 90},
        ),
      );
    });

    test('refuses at is_rate_limited, after is_method_allowed', () async {
      final refused = await third(perIp());
      expect(
        refused.trace.steps.whereType<NodeVisited>().map((step) => step.node),
        containsAllInOrder([Node.isMethodAllowed, Node.isRateLimited]),
      );
    });

    test('refuses before the interceptors', () async {
      final f = perIp();
      await third(f);
      expect(f.counter.calls, 2);
    });

    test('gives another IP its own count', () async {
      final f = perIp();
      await third(f);
      expect((await f.send(MkRequest.get('/a'), ip: '198.51.100.1')).status, 204);
    });

    test('lets a request pass again when the wait ends', () async {
      final f = perIp();
      await third(f);
      // The sliding window gives weight to the previous window, so the wait is 90 seconds.
      clock.advance(const Duration(seconds: 90));
      expect((await f.send(MkRequest.get('/a'))).status, 204);
    });
  });

  group('a default limit of 3 and a limit of 1 on /a and /b', () {
    Fixture shared() => Fixture(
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

    test('counts the limit of an endpoint for that endpoint only', () async {
      final f = shared();
      await f.send(MkRequest.get('/a'));
      expect((await f.send(MkRequest.get('/b'))).status, 204);
    });

    test('refuses a second request to /a with the limit of the endpoint', () async {
      final f = shared();
      await f.send(MkRequest.get('/a'));
      expect(await f.send(MkRequest.get('/a')), hasIssue(params: containsPair('policy', 'own')));
    });

    test('does not count an exempt endpoint', () async {
      expect(await shared().statuses(5, () => MkRequest.get('/health')), [204, 204, 204, 204, 204]);
    });

    test('counts the default limit across all endpoints', () async {
      final f = shared();
      await f.send(MkRequest.get('/a'));
      await f.send(MkRequest.get('/b'));
      expect((await f.send(MkRequest.get('/c'))).status, 204);
      expect(await f.send(MkRequest.get('/c')), hasIssue(params: containsPair('policy', 'shared')));
    });
  });

  test('a limit by subject counts each caller, and falls back to the IP for an anonymous caller', () async {
    final f = Fixture([
      get(
        '/me',
        auth: .optional,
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
        auth: .required,
        limits: const [
          RateLimit.perTenant(1, every: .month, name: 'monthly', kind: .quota),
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

  group('the hooks of the app', () {
    Fixture byTeam() => Fixture(
      [
        get(
          '/teams',
          auth: .required,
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

    test('give the size of a limit', () async {
      final statuses = await byTeam().statuses(
        4,
        () => MkRequest.get('/teams'),
        headers: {'x-user': 'pro', 'x-tenant': 'red'},
      );
      expect(statuses, [204, 204, 204, 429]);
    });

    test('give the key of byContext, so another team has its own count', () async {
      final f = byTeam();
      await f.statuses(4, () => MkRequest.get('/teams'), headers: {'x-user': 'pro', 'x-tenant': 'red'});
      final statuses = await f.statuses(
        2,
        () => MkRequest.get('/teams'),
        headers: {'x-user': 'sam', 'x-tenant': 'blue'},
      );
      expect(statuses, [204, 204]);
    });
  });

  test('a limit by API key id counts only a verified key, so a refused key does not lock out the owner', () async {
    final f = Fixture(
      [
        get(
          '/keys',
          auth: .required,
          limits: const [RateLimit.perApiKeyId(1, per: minute, name: 'per-key')],
        ),
      ],
      RateLimits(clock: clock, apiKeyIdOf: (request) => request.header('x-key-id')),
    );
    expect(await f.statuses(3, () => MkRequest.get('/keys'), headers: {'x-user': 'bad', 'x-key-id': 'k1'}), [
      401,
      401,
      401,
    ]);
    expect(await f.statuses(2, () => MkRequest.get('/keys'), headers: {'x-user': 'sam', 'x-key-id': 'k1'}), [204, 429]);
    expect(await f.statuses(1, () => MkRequest.get('/keys'), headers: {'x-user': 'kim', 'x-key-id': 'k2'}), [204]);
    expect(await f.statuses(2, () => MkRequest.get('/keys'), headers: {'x-user': 'ann'}), [204, 204]);
  });

  test('a failed authentication still counts toward a limit by IP', () async {
    final f = Fixture([
      get(
        '/private',
        auth: .required,
        limits: const [RateLimit.perIp(2, per: minute, name: 'per-ip')],
      ),
    ], RateLimits(clock: clock));
    expect(await f.statuses(3, () => MkRequest.get('/private'), headers: {'x-user': 'bad'}), [401, 401, 429]);
  });

  group('if the store fails', () {
    Fixture failing(RateLimitFailure mode) => Fixture([
      get(
        '/a',
        limits: const [RateLimit.perIp(1, per: minute, name: 'per-ip')],
      ),
    ], RateLimits(clock: clock, store: _BrokenStore(), onStoreFailure: mode));

    test('allow lets each request through, and writes a log line for each', () async {
      final allow = failing(.allow);
      expect(await allow.statuses(3, () => MkRequest.get('/a')), [204, 204, 204]);
      expect(allow.logs.where((line) => line.contains('The rate limit store failed.')), hasLength(3));
    });

    test('deny gives 503', () async {
      expect(await failing(.deny).send(MkRequest.get('/a')), hasStatus(503));
    });

    test('local counts in memory', () async {
      expect(await failing(.local).statuses(2, () => MkRequest.get('/a')), [204, 429]);
    });
  });

  group('a limit by address of 2 requests', () {
    late Fixture f;
    setUp(
      () => f = Fixture([
        get(
          '/a',
          limits: const [RateLimit.perIp(2, per: minute, name: 'per-ip')],
        ),
      ], RateLimits(clock: clock)),
    );

    Future<List<int>> statusesFrom(List<String> ips) async => [
      for (final ip in ips) (await f.send(MkRequest.get('/a'), ip: ip)).status,
    ];

    test('counts an IPv6 client by its /64 network', () async {
      expect(await statusesFrom(['2001:db8:0:1::1', '2001:DB8:0:1:ffff::2', '[2001:db8:0:1::3]']), [204, 204, 429]);
    });

    test('counts another /64 network apart', () async {
      expect(await statusesFrom(['2001:db8:0:1::1', '2001:db8:0:1::2', '2001:db8:0:2::1']), [204, 204, 204]);
    });

    test('counts a mapped IPv4 address as the same IPv4 address', () async {
      expect(await statusesFrom(['::ffff:198.51.100.7', '198.51.100.7', '198.51.100.7']), [204, 204, 429]);
    });
  });

  test('requests with no client address share one counter, and limits that are off do not count', () async {
    final f = Fixture([
      get(
        '/a',
        limits: const [RateLimit.perIp(2, per: minute, name: 'per-ip')],
      ),
    ], RateLimits(clock: clock));
    expect(await f.statuses(3, () => MkRequest.get('/a'), ip: null), [204, 204, 429]);
    expect(await f.statuses(1, () => MkRequest.get('/a')), [204]);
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

void headerTests() {
  late MkClock clock;
  setUp(() => clock = MkClock(t0));

  test('each response lists the policies, and RateLimit gives the policy with the fewest requests left', () async {
    final f = Fixture(
      [
        get(
          '/a',
          limits: const [RateLimit.perIp(2, per: Duration(seconds: 10), name: 'burst')],
        ),
        get('/free'),
      ],
      RateLimits(
        clock: clock,
        defaults: const [RateLimit.perIp(100, per: minute, name: 'per-ip', algorithm: .fixedWindow)],
      ),
    );
    final first = await f.send(MkRequest.get('/a'));
    expect(first.headers.first('ratelimit-policy'), '"per-ip";q=100;w=60, "burst";q=2;w=10');
    expect(first.headers.first('ratelimit'), '"burst";r=1;t=20');
    expect(first.headers.first('retry-after'), isNull);
    final free = await f.send(MkRequest.get('/free'));
    expect(free.headers.first('ratelimit'), '"per-ip";r=98;t=60');
  });

  test('a 429 has Retry-After, and RateLimit names the policy that refused it with r=0', () async {
    final f = Fixture([
      get(
        '/a',
        limits: const [RateLimit.perIp(1, per: minute, name: 'per-ip', algorithm: .fixedWindow)],
      ),
    ], RateLimits(clock: clock));
    await f.send(MkRequest.get('/a'));
    clock.advance(const Duration(seconds: 15, milliseconds: 500));
    final refused = await f.send(MkRequest.get('/a'));
    expect(refused, hasStatus(429));
    expect(refused.headers.first('retry-after'), '45');
    expect(refused.headers.first('ratelimit'), '"per-ip";r=0;t=45');
    expect(refused.headers.first('ratelimit-policy'), '"per-ip";q=1;w=60');
  });

  test('a store that fails with deny gives 503 with Retry-After of the shortest window', () async {
    final f = Fixture([
      get(
        '/a',
        limits: const [RateLimit.perIp(1, per: Duration(seconds: 30), name: 'per-ip')],
      ),
    ], RateLimits(clock: clock, store: _BrokenStore(), onStoreFailure: .deny));
    final refused = await f.send(MkRequest.get('/a'));
    expect(refused, hasStatus(503));
    expect(refused.headers.values('retry-after'), ['30'], reason: 'one header, not two');
    expect(refused.headers.first('ratelimit'), isNull);
  });

  test('an endpoint with no limits has no rate-limit headers, and its own limits are in its documented issues', () {
    final limited = get(
      '/a',
      limits: const [
        RateLimit.perTenant(1, every: .month, name: 'monthly', kind: .quota),
      ],
    );
    expect(limited.documentedIssues[429], {RateLimited.info, QuotaExceeded.info});
    expect(get('/b').documentedIssues[429], isNull);
    expect(get('/c', limits: const [RateLimit.exempt(reason: 'x')]).documentedIssues[429], isNull);
  });
}
