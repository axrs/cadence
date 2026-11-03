/// The limits, the authenticator, the app and the roots of the recipe.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'reports.dart';

// #docregion limits
/// The limits of each endpoint of the app.
///
/// - `per-user`: one user cannot use all of the rate of the tenant.
/// - `tenant-rate`: the requests of the tenant in each minute. The hook `plan-rate` gives the size from the plan.
/// - `monthly-calls`: the quota of the tenant in each month. The hook `plan-calls` gives the size from the plan.
const tenantLimits = [
  RateLimit.perSubject(30, per: Duration(minutes: 1), name: 'per-user'),
  RateLimit.perTenant(10, per: Duration(minutes: 1), name: 'tenant-rate', sizedBy: LimitHook('plan-rate')),
  RateLimit.perTenant(
    200,
    every: .month,
    name: 'monthly-calls',
    kind: .quota,
    sizedBy: LimitHook('plan-calls'),
  ),
];

/// The functions of the hooks. The authenticator puts the plan of the tenant in the claim `plan`.
final planHooks = <String, RateLimitHook>{
  'plan-rate': RateLimitHook.size((ctx) => _planOf(ctx)?.rate),
  'plan-calls': RateLimitHook.size((ctx) => _planOf(ctx)?.monthlyCalls),
};

Plan? _planOf(RequestContext ctx) => switch (ctx.identity?.claims['plan']) {
  // The map of the names gives `null` for an unknown name. `byName` throws.
  // ignore: avoid-enum-values-by-index
  final String name => Plan.values.asNameMap()[name],
  _ => null,
};
// #enddocregion limits

// #docregion auth
/// Finds the user of a bearer token in a fixed table, and adds the tenant and its plan to the identity.
///
/// Warning: Do not use this authenticator in production. The tokens are fixed texts. Use it only on a local machine
/// and in tests. A real authenticator reads the tenant from a claim of the token.
final class LocalAuthenticator implements Authenticator<ReportsRoot> {
  /// Makes the authenticator.
  const LocalAuthenticator();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, ReportsRoot dependencies) async {
    final header = request.header('authorization');
    if (header == null) return const Anonymous();
    final subject = header.startsWith('Bearer local-') ? header.substring(13) : null;
    final tenant = dependencies.users[subject];
    final plan = dependencies.plans[tenant];
    if (subject == null || tenant == null || plan == null) {
      return Refused(Issues.single(const AuthenticationInvalid('the token is not known')));
    }
    return Authenticated(
      Identity(
        subject: subject,
        issuer: 'reports-local',
        kind: .user,
        tenant: tenant,
        claims: {'plan': plan.name},
      ),
    );
  }
}
// #enddocregion auth

/// The routes of the recipe.
const reportRoutes = <Route<Object?, ReportsRoot>>[
  Route<String, ReportsRoot>.of(getReport, ReportHandler.new),
  Route<String, ReportsRoot>.of(exportReport, ReportHandler.new),
];

/// Builds the app from the [root]. The function does no I/O. The default [auth] is [LocalAuthenticator].
///
/// The counts are in the memory of the process. If you run more than one instance, give a shared store, for
/// example `DynamoRateLimitStore` of `cadence_aws`.
Checked<App<ReportsRoot, ReportsRoot>> buildReportsApp(
  ReportsRoot root, {
  Authenticator<ReportsRoot>? auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
  LogPolicy? logs,
}) => App.build<ReportsRoot, ReportsRoot>(
  routes: reportRoutes,
  root: root,
  work: const UnitOfWork.none(reason: 'the reports are read only'),
  rateLimits: RateLimits(defaults: tenantLimits, hooks: planHooks),
  authenticator: auth ?? const LocalAuthenticator(),
  security: security,
  observability: logs == null ? const Observability.stdout() : Observability(logs: logs),
);

/// Makes the root of the recipe: the tenant `acme` on the free plan, and the tenant `globex` on the pro plan.
///
/// The token of each user is `local-<subject>`, for example `local-ana`.
ReportsRoot toolingRoot() => const ReportsRoot(
  plans: {'acme': .free, 'globex': .pro},
  users: {'ana': 'acme', 'ben': 'acme', 'cy': 'globex', 'di': 'globex'},
  reports: {
    'rep_1': Report(id: 'rep_1', tenant: 'acme', title: 'Sales by week'),
    'rep_2': Report(id: 'rep_2', tenant: 'globex', title: 'Stock by store'),
  },
);
