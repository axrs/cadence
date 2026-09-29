/// The authenticators: they find the identity of the caller of a request.
library;

import 'package:cadence_contract/cadence_contract.dart';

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
  const Authenticated(this.identity);

  /// The identity of the caller.
  final Identity identity;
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
  Future<AuthOutcome> authenticate(RawRequest request, D dependencies);
}

/// Finds the user of the app for the [subject]. The app writes it with its own dependencies.
///
/// A `Pass(null)` means that the subject has no user. Then the response is `403` with `IdentityUnresolvable`.
typedef ResolveUser<D> = Future<Checked<Object?>> Function(D dependencies, String subject);

/// An authenticator that makes each request [Anonymous].
///
/// Use it for an app with no protected routes, for example the outbox relay, scheduled jobs and local tools. It is
/// the default authenticator of `App.build`. If a route has `Authentication.required` and uses this authenticator,
/// `App.build` gives a `Fail`.
final class NoAuthenticator<D> implements Authenticator<D> {
  /// Makes the authenticator.
  const NoAuthenticator();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, D dependencies) async => const Anonymous();

  @override
  String toString() => 'NoAuthenticator';
}
