/// The samples of the section about browser sessions in the guide to authentication.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// The dependencies of the routes: the sessions.
typedef PortalDeps = ({Sessions sessions});

/// A sign-in with a name and a password.
final class IncomingSignIn {
  /// Makes the request.
  const IncomingSignIn(this.user, this.password);

  /// The name of the user.
  final String user;

  /// The password.
  final String password;

  /// The contract of the request.
  static const contract = RequestContract<IncomingSignIn>(name: 'IncomingSignIn', read: _read, body: .required);

  static Checked<IncomingSignIn> _read(RequestReader r) {
    final body = r.body(const ObjectRule<IncomingSignIn>(_body));
    return r.build(() => body.value);
  }

  static Checked<IncomingSignIn> _body(ObjectReader f) {
    final user = f.required('user', const TextRule(maxLength: 100));
    final password = f.required('password', const TextRule(maxLength: 200));
    return f.build(() => IncomingSignIn(user.value, password.value));
  }
}

/// The name of a user.
const _name = Contract<String>(name: 'Name', schema: TextRule(), toData: _text);

String _text(String text) => text;

Checked<void> _readNothing(RequestReader r) => r.build(() {});

/// `POST /sign-in`. Each sign-in makes a new session.
const signIn = Endpoint<IncomingSignIn>.post(
  '/sign-in',
  name: 'SignIn',
  incoming: IncomingSignIn.contract,
  authentication: .optional,
  idempotency: Idempotency.notApplicable(reason: 'each sign-in makes a new session'),
  responses: {204: ResponseSpec.empty()},
  issues: {AuthenticationInvalid.info},
);

/// `GET /me`. The name of the caller.
const me = Endpoint<void>.get(
  '/me',
  name: 'Me',
  incoming: RequestContract<void>(name: 'IncomingMe', read: _readNothing),
  authentication: .required,
  responses: {200: ResponseSpec.of(_name)},
);

/// `POST /sign-out`.
const signOut = Endpoint<void>.post(
  '/sign-out',
  name: 'SignOut',
  incoming: RequestContract<void>(name: 'IncomingSignOut', read: _readNothing),
  authentication: .optional,
  idempotency: Idempotency.notApplicable(reason: 'a second sign-out changes nothing'),
  responses: {204: ResponseSpec.empty()},
);

// #docregion cross-site
/// The security policy of the portal. The engine refuses a write from another site to each endpoint that
/// authenticates with the session cookie. The admin site of the portal can also write.
const portalSecurity = SecurityPolicy.strict(crossSite: CrossSiteWrites(origins: {'https://admin.portal.example'}));
// #enddocregion cross-site

// #docregion setup
/// Makes the sessions and the app. A session ends after 30 minutes with no use, or 12 hours after the sign-in.
Checked<SimpleApp<PortalDeps>> buildPortal(SessionStore store, {Clock clock = const Clock.system()}) {
  final sessions = Sessions(store: store, clock: clock);
  return App.build(
    routes: portalRoutes,
    root: (sessions: sessions),
    authenticator: sessions.authenticator(),
    work: const UnitOfWork.none(reason: 'the sessions are in the store'),
    security: portalSecurity,
  );
}
// #enddocregion setup

// #docregion sign-in
/// Checks the password, then starts a session with a new id. The session keeps the token of the upstream service.
final class SignInHandler extends ActionHandler<IncomingSignIn> {
  /// Makes the handler.
  const SignInHandler(this.sessions);

  /// The sessions.
  final Sessions sessions;

  @override
  Future<Reply> handle(IncomingSignIn incoming, RequestContext ctx) async {
    // The app checks the password, or does the OAuth flow. This sample accepts one password.
    if (incoming.password != 'correct horse') return Reply.fail(const AuthenticationInvalid('password'));
    final started = await sessions.start(
      incoming.user,
      data: {'upstreamToken': 'tok_${incoming.user}'},
      replacing: ctx.identity,
    );
    return Reply.from(started, (started) => const Reply.noContent().cookie(started.cookie));
  }
}
// #enddocregion sign-in

// #docregion me
/// Gives the name of the caller. The data of the session has the token for the upstream service.
final class MeHandler extends ActionHandler<void> {
  /// Makes the handler.
  const MeHandler();

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async {
    final identity = ctx.identity!;
    final token = identity.sessionData['upstreamToken'];
    return Reply.ok(_name.of('${identity.subject} ($token)'));
  }
}
// #enddocregion me

// #docregion sign-out
/// Removes the session from the store, and the cookie from the browser.
final class SignOutHandler extends ActionHandler<void> {
  /// Makes the handler.
  const SignOutHandler(this.sessions);

  /// The sessions.
  final Sessions sessions;

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async =>
      Reply.from(await sessions.end(ctx.identity), (cookie) => const Reply.noContent().cookie(cookie));
}
// #enddocregion sign-out

/// The routes of the portal.
final portalRoutes = <Route<Object?, PortalDeps>>[
  Route.of(signIn, (deps) => SignInHandler(deps.sessions)),
  Route.of(me, (_) => const MeHandler()),
  Route.of(signOut, (deps) => SignOutHandler(deps.sessions)),
];
