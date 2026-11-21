/// The samples of the guide to cookies.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// The dependencies of the routes: the function that makes the id of a new session.
typedef CookieDeps = ({String Function() newSessionId});

/// A request with no parts that the handler reads.
const _incomingNothing = RequestContract<void>(name: 'IncomingNothing', read: _readNothing);

Checked<void> _readNothing(RequestReader r) => r.build(() {});

/// `POST /sign-in`. The response sets the session cookie and sends the browser to `/`.
const signIn = Endpoint<void>.post(
  '/sign-in',
  name: 'SignIn',
  incoming: _incomingNothing,
  authentication: .none,
  idempotency: Idempotency.notApplicable(reason: 'each sign-in makes a new session'),
  responses: {303: ResponseSpec.empty()},
);

/// `POST /sign-out`. The response removes the session cookie.
const signOut = Endpoint<void>.post(
  '/sign-out',
  name: 'SignOut',
  incoming: _incomingNothing,
  authentication: .none,
  idempotency: Idempotency.notApplicable(reason: 'a second sign-out changes nothing'),
  responses: {204: ResponseSpec.empty()},
);

// #docregion sign-in
/// Makes a session, and gives its id to the browser in the cookie `__Host-session`.
final class SignInHandler extends ActionHandler<void> {
  /// Makes the handler.
  const SignInHandler(this.newSessionId);

  /// Makes the id of a new session.
  final String Function() newSessionId;

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async {
    // The defaults are the prefix __Host-, Path=/, Secure, HttpOnly and SameSite=Lax.
    final cookie = SetCookie.of('session', newSessionId(), maxAge: const Duration(hours: 8));
    return Reply.from(cookie, (cookie) => Reply.seeOther(Uri(path: '/')).cookie(cookie));
  }
}
// #enddocregion sign-in

// #docregion sign-out
/// Removes the cookie `__Host-session` from the browser.
final class SignOutHandler extends ActionHandler<void> {
  /// Makes the handler.
  const SignOutHandler();

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async =>
      Reply.from(SetCookie.expire('session'), (cookie) => const Reply.noContent().cookie(cookie));
}
// #enddocregion sign-out

/// The routes of the guide.
final cookieRoutes = <Route<Object?, CookieDeps>>[
  Route.of(signIn, (deps) => SignInHandler(deps.newSessionId)),
  Route.of(signOut, (_) => const SignOutHandler()),
];
