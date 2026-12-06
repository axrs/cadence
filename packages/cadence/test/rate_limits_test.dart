import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

Checked<String> _nothing(RequestReader r) => r.build(() => '');

Endpoint<String> endpoint(
  String name, {
  Authentication authentication = .required,
  List<RateLimit> rateLimits = const [],
}) => Endpoint<String>(
  name: name,
  method: HttpMethod.get,
  path: '/${name.toLowerCase()}',
  incoming: const RequestContract<String>(name: 'IncomingNothing', read: _nothing),
  authentication: authentication,
  responses: const {204: ResponseSpec.empty()},
  rateLimits: rateLimits,
);

final class _Handler extends ActionHandler<String> {
  const _Handler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => const Reply.noContent();
}

const perIp = RateLimit.perIp(300, per: Duration(minutes: 1), name: 'per-ip');
const perSubject = RateLimit.perSubject(120, per: Duration(minutes: 1), name: 'per-subject');

Checked<App<String, String>> build(List<Endpoint<String>> endpoints, RateLimits limits) => App.build<String, String>(
  routes: [for (final e in endpoints) Route.of(e, (_) => const _Handler())],
  root: 'root',
  work: const UnitOfWork.none(reason: 'a test'),
  authenticator: MkAuthenticator.anonymous(),
  rateLimits: limits,
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
);

List<(String?, Object?)> issuesOf(Checked<Object?> built) =>
    (built.issuesOrNull?.errors ?? const <Issue>[]).map((issue) => (issue.pointer, issue.kind)).toList();

/// Builds an app with two limits of one name, an exempt default, a wrong value, and an exempt with limits.
Checked<App<String, String>> buildBadLimits() => build(
  [
    endpoint(
      'Dup',
      rateLimits: [const RateLimit.perIp(1, per: Duration(seconds: 1), name: 'per-ip')],
    ),
    endpoint(
      'Mixed',
      rateLimits: [
        const RateLimit.exempt(reason: 'x'),
        perIp,
      ],
    ),
  ],
  const RateLimits(
    defaults: [
      perIp,
      RateLimit.exempt(reason: 'no'),
      RateLimit.perIp(0, per: Duration(seconds: 1), name: 'zero'),
    ],
  ),
);

/// Builds an app with a hook that has no function, and a hook of the wrong kind.
Checked<App<String, String>> buildBadHooks() => build(
  [
    endpoint(
      'Teams',
      rateLimits: [
        const RateLimit.byContext('per-team', LimitHook('team'), 10, per: Duration(minutes: 1)),
        const RateLimit.perTenant(100, every: .month, name: 'quota', kind: .quota, sizedBy: LimitHook('plan')),
      ],
    ),
  ],
  RateLimits(hooks: {'plan': RateLimitHook.key((ctx) => 'x')}),
);

void main() {
  group('RateLimits.of', () {
    const limits = RateLimits(defaults: [perIp, perSubject]);

    test('adds the limits of the endpoint to the defaults of the app', () {
      const own = RateLimit.perIp(10, per: Duration(minutes: 5), name: 'login-attempts');
      expect(limits.of(endpoint('Login', rateLimits: [own])), [perIp, perSubject, own]);
    });

    test('gives no limits for an exempt endpoint, or if the limits are off', () {
      expect(limits.of(endpoint('Health', rateLimits: [const RateLimit.exempt(reason: 'health checks')])), isEmpty);
      expect(const RateLimits.none(reason: 'a test').of(endpoint('Any', rateLimits: [perIp])), isEmpty);
    });

    test('leaves out a default that needs the identity on an endpoint that does not authenticate', () {
      expect(limits.of(endpoint('Public', authentication: .none)), [perIp]);
      expect(limits.of(endpoint('Optional', authentication: .optional)), [perIp, perSubject]);
    });
  });

  group('App.build', () {
    test('builds an app with limits across the app, on one endpoint, and an exempt endpoint', () {
      final built = build(
        [
          endpoint('List'),
          endpoint(
            'Export',
            rateLimits: [const RateLimit.perTenant(5, per: Duration(hours: 1), name: 'exports')],
          ),
          endpoint('Health', rateLimits: [const RateLimit.exempt(reason: 'health checks')]),
        ],
        const RateLimits(defaults: [perIp, perSubject]),
      );
      expect(built, isPass());
      expect(built.valueOrNull!.rateLimits.defaults, [perIp, perSubject]);
    });

    test('fails for a limit by subject on an endpoint that does not authenticate', () {
      final built = build(
        [
          endpoint('Public', authentication: .none, rateLimits: [perSubject]),
        ],
        const RateLimits(),
      );
      expect(issuesOf(built), [
        ('/routes/Public', const Inconsistent(['authentication', 'rateLimits'], 'rate_limit_needs_identity')),
      ]);
    });

    test('fails for a limit by API key id on an endpoint that does not authenticate', () {
      final built = build(
        [
          endpoint(
            'Public',
            authentication: .none,
            rateLimits: [const RateLimit.perApiKeyId(10, per: Duration(minutes: 1), name: 'per-key')],
          ),
        ],
        RateLimits(apiKeyIdOf: (request) => request.header('x-key-id')),
      );
      expect(issuesOf(built), [
        ('/routes/Public', const Inconsistent(['authentication', 'rateLimits'], 'rate_limit_needs_identity')),
      ]);
    });

    test('fails for a hook with no function', () {
      final issues = issuesOf(buildBadHooks());
      expect(issues, hasLength(2));
      expect(issues.first, ('/routes/Teams', const Required()));
    });

    test('fails for a hook of the wrong kind', () {
      expect(
        issuesOf(buildBadHooks()).last,
        ('/routes/Teams', const Inconsistent(['rateLimits', 'hooks'], 'wrong_hook_kind')),
      );
    });

    group('with bad limits in the defaults and in the routes', () {
      late List<(String?, Object?)> issues;
      setUp(() => issues = issuesOf(buildBadLimits()));

      test('fails for each bad limit, at its place', () {
        expect(issues.map((issue) => issue.$1), [
          '/settings/rateLimits',
          '/settings/rateLimits',
          '/routes/Dup',
          '/routes/Mixed',
        ]);
      });

      test('fails for an exempt default, and for a wrong value', () {
        expect(issues[0].$2, const Inconsistent(['defaults'], 'exempt_in_defaults'));
        expect(issues[1].$2, const Inconsistent(['rateLimits'], 'invalid_rate_limit'));
      });

      test('fails for two limits with one name', () {
        expect((issues[2].$2! as DuplicateItem).params, {'index': 0, 'by': 'name'});
      });

      test('fails for an exempt with limits', () {
        expect(issues[3].$2, const Inconsistent(['rateLimits'], 'exempt_with_limits'));
      });
    });

    test('does no checks if the limits are off', () {
      final built = build(
        [
          endpoint('Public', authentication: .none, rateLimits: [perSubject]),
        ],
        const RateLimits.none(reason: 'a test'),
      );
      expect(built, isPass());
    });
  });
}
