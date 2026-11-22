/// The samples of the guide to rate limits and quotas.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// A request to sign in.
typedef IncomingSignIn = ({String email, String password});

Checked<IncomingSignIn> _readSignIn(RequestReader r) {
  final body = r.body(const ObjectRule<IncomingSignIn>(_signIn));
  return r.build(() => body.value);
}

Checked<IncomingSignIn> _signIn(ObjectReader f) {
  final email = f.required('email', const TextRule(minLength: 3, maxLength: 254));
  final password = f.required('password', const TextRule(minLength: 1, maxLength: 200));
  return f.build(() => (email: email.value, password: password.value));
}

// #docregion endpoint
/// Gives the email of a sign-in, in lower case, from the decoded body. The limit runs before the contract parses
/// the body, so the function reads the data itself.
String? emailOf(RequestParts parts) => switch (parts.body?.data) {
  {'email': final String email} => email.toLowerCase(),
  _ => null,
};

/// `POST /sessions`. Ten attempts from one address in five minutes, and five attempts for one account in fifteen.
const signIn = Endpoint<IncomingSignIn>.post(
  '/sessions',
  name: 'SignIn',
  incoming: RequestContract(name: 'IncomingSignIn', read: _readSignIn, body: .required),
  authentication: .none,
  idempotency: Idempotency.notApplicable(reason: 'a second session is harmless'),
  rateLimits: [
    RateLimit.perIp(10, per: Duration(minutes: 5), name: 'login-attempts'),
    RateLimit.byRequest('per-email', emailOf, 5, per: Duration(minutes: 15)),
  ],
  responses: {204: ResponseSpec.empty()},
);
// #enddocregion endpoint

/// Accepts each sign-in. A real handler checks the password.
final class SignInHandler extends ActionHandler<IncomingSignIn> {
  /// Makes the handler.
  const SignInHandler();

  @override
  Future<Reply> handle(IncomingSignIn incoming, RequestContext ctx) async => const Reply.noContent();
}

// #docregion app
/// The limits of the app: each endpoint also gets these defaults.
///
/// The quota of each tenant is 1000 calls in each month, or the number of its plan. The hook gives that number.
const appLimits = [
  RateLimit.perIp(300, per: Duration(minutes: 1), name: 'per-ip'),
  RateLimit.perTenant(
    1000,
    every: .month,
    name: 'monthly-quota',
    kind: .quota,
    sizedBy: LimitHook('plan-calls'),
  ),
];

/// The function of the hook `plan-calls`: the monthly calls of the plan of the caller.
final limitHooks = <String, RateLimitHook>{
  'plan-calls': RateLimitHook.size((ctx) => ctx.identity?.claims['plan'] == 'pro' ? 100000 : null),
};
// #enddocregion app

// #docregion concurrent
/// The limits of a slow export. At most four exports run at the same time, and eight more wait for a maximum of two
/// seconds. One tenant has a maximum of two exports in flight.
const exportLimits = [
  RateLimit.concurrent(4, name: 'exports', queue: 8, wait: Duration(seconds: 2)),
  RateLimit.concurrent(2, name: 'exports-per-tenant', by: .tenant),
];
// #enddocregion concurrent

/// The routes of the sample.
const sessionRoutes = <Route<Object?, Object?>>[Route<IncomingSignIn, Object?>.of(signIn, _signInHandler)];

SignInHandler _signInHandler(Object? deps) => const SignInHandler();
