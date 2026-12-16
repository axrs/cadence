/// The authenticators: they find the identity of the caller of a request.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../app/app.dart';
import '../http/raw_request.dart';
import 'identity.dart';

/// The result of an [Authenticator].
sealed class AuthOutcome {
  const AuthOutcome();
}

/// The request has no credential. The caller is anonymous.
final class Anonymous extends AuthOutcome {
  /// Makes the outcome.
  ///
  /// If the endpoint needs a caller, the response is `401`, and each value of [challenges] is a `WWW-Authenticate`
  /// header.
  const Anonymous({this.challenges = const []});

  /// The `WWW-Authenticate` values for a `401`, for example `Bearer realm="shop"`.
  final List<String> challenges;
}

/// The authenticator found the [identity] of the caller.
final class Authenticated extends AuthOutcome {
  /// Makes the outcome with the [identity].
  ///
  /// Give [warnings] for a failure that does not stop the authentication, for example a failed write of the time of
  /// the last use.
  const Authenticated(this.identity, {this.warnings});

  /// The identity of the caller.
  final Identity identity;

  /// The issues of a failure that did not stop the authentication, or `null`.
  ///
  /// The engine writes them to the log as a warning, and the trace gets the note `auth.warning` with their codes. The
  /// request continues.
  final Issues? warnings;
}

/// The request has a credential, but the authenticator refused it. The [issues] give `401` or `403` by their kind.
final class Refused extends AuthOutcome {
  /// Makes the outcome with the [issues].
  ///
  /// If the response is `401`, each value of [challenges] is a `WWW-Authenticate` header.
  const Refused(this.issues, {this.challenges = const []});

  /// Why the authenticator refused the credential.
  final Issues issues;

  /// The `WWW-Authenticate` values for a `401`, for example `Bearer error="invalid_token"`.
  final List<String> challenges;
}

/// Finds the identity of the caller of a request.
///
/// [D] is the dependency type of the app. An authenticator can use it, for example to find the user of a subject.
abstract interface class Authenticator<D> {
  /// Reads the credential of [request], and gives the outcome. This method must not throw.
  Future<AuthOutcome> authenticate(RawRequest request, D deps);
}

/// Finds the user of the app for the [subject]. The app writes it with its own dependencies.
///
/// A `Pass(null)` means that the subject has no user. Then the response is `403` with `IdentityUnresolvable`.
typedef ResolveUser<D> = Future<Checked<Object?>> Function(String subject, D deps);

/// An authenticator that makes each request [Anonymous].
///
/// Use it for an app with no protected routes, for example the outbox relay, scheduled jobs and local tools. It is
/// the default authenticator of `App.build`. If a route has `Authentication.required` and uses this authenticator,
/// `App.build` gives a `Fail`.
final class NoAuthenticator<D> implements Authenticator<D> {
  /// Makes the authenticator.
  const NoAuthenticator();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, D deps) async => const Anonymous();

  @override
  String toString() => 'NoAuthenticator';
}

/// An authenticator that can read a cookie of the request, for example the cookie of a session.
///
/// A browser sends a cookie also with a request that a page of another site makes. Thus the engine checks each
/// write to an endpoint with such an authenticator (see `CrossSiteWrites`).
abstract interface class ReadsCookies {
  /// Whether the authenticator reads a cookie. A wrapper of other authenticators gives `true` if one of them does.
  bool get readsCookies;
}

/// An authenticator that trusts the claims that a gateway verified before the app, for example an API Gateway
/// authorizer.
///
/// The authenticator does not verify a token. Thus it is safe only on a runtime with a gateway, for example AWS
/// Lambda behind API Gateway. On a runtime with no gateway, the adapter refuses the app at startup with
/// [refuseGatewayTrust].
abstract interface class TrustsGateway {}

/// Gives a `Fail` if the [authenticator] trusts the claims of a gateway ([TrustsGateway]).
///
/// An adapter with no gateway calls this method at startup, for example shelf, relic or dart_frog. The [runtime]
/// is the name of the adapter. The issue is `Inconsistent` at `/settings/authenticator`. This method does not
/// throw.
Checked<void> refuseGatewayTrust(Authenticator<Object?> authenticator, {required String runtime}) =>
    switch (_gatewayTrustIssue(authenticator, runtime: runtime, at: const IssuePath.from(.internal) / 'settings')) {
      final issue? => Fail(Issues.of(issue)),
      null => .ok,
    };

/// Gives a `Fail` if an authenticator of the [app] trusts the claims of a gateway ([TrustsGateway]).
///
/// The method examines the authenticator of the app and the authenticator of each route. The issue of a route is at
/// `/settings/routes/<name>/authenticator`, with the name of its endpoint. Each adapter with no gateway calls this
/// method at startup. This method does not throw.
Checked<void> refuseGatewayTrustOf(App<Object?, Object?> app, {required String runtime}) {
  final settings = const IssuePath.from(.internal) / 'settings';
  final issues = [
    ?_gatewayTrustIssue(app.authenticator, runtime: runtime, at: settings),
    for (final route in app.routes)
      if (route.authenticator case final authenticator?)
        ?_gatewayTrustIssue(
          authenticator,
          runtime: runtime,
          at: settings / 'routes' / route.endpoint.name,
        ),
  ];
  return switch (Issues.tryOf(issues)) {
    final found? => Fail(found),
    null => .ok,
  };
}

/// Gives the issue of an [authenticator] that trusts a gateway, at `<at>/authenticator`, or `null`.
Issue? _gatewayTrustIssue(Authenticator<Object?> authenticator, {required String runtime, required IssuePath at}) {
  // An authenticator of another package can implement `TrustsGateway`.
  // ignore: avoid-unnecessary-type-assertions
  if (authenticator is! TrustsGateway) return null;
  return Issue(
    const Inconsistent(['authenticator', 'runtime'], 'gateway_claims_need_gateway'),
    at: at / 'authenticator',
    hint: Because(
      'authenticator: ${authenticator.runtimeType} trusts claims that a gateway verified, but $runtime has no gateway. '
      'Verify the token in the app, for example with BearerJwtAuthenticator.',
    ),
  );
}
