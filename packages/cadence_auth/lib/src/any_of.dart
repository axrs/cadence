/// An authenticator that accepts more than one kind of credential.
library;

import 'package:cadence/cadence.dart';

/// An authenticator that can tell, with a cheap check of the shape, whether a request has its credential.
abstract interface class RecognisingAuthenticator<D> implements Authenticator<D> {
  /// Whether the request has a credential of this authenticator. This check does not verify the credential.
  bool recognises(RawRequest request);

  /// The `WWW-Authenticate` values for a request with no credential.
  List<String> get challenges;
}

/// Gives each request to the first authenticator that recognises its credential.
///
/// The rules are:
///
/// - Only the first authenticator that recognises the credential decides. Thus a JWT is never tried as an API key.
/// - If that authenticator refuses the credential, the result is `Refused`. The next authenticators do not get the
///   request, because a bad credential must not fall through to a weaker method.
/// - If no authenticator recognises a credential, the result is `Anonymous` with the challenges of all the
///   authenticators. The `authentication` of the endpoint then decides.
final class AnyOf<D> implements RecognisingAuthenticator<D> {
  /// Makes the authenticator. The sequence of [authenticators] is the sequence of the checks.
  const AnyOf(this.authenticators);

  /// The authenticators, in the sequence of the checks.
  final List<RecognisingAuthenticator<D>> authenticators;

  @override
  bool recognises(RawRequest request) => authenticators.any((authenticator) => authenticator.recognises(request));

  @override
  List<String> get challenges => [for (final authenticator in authenticators) ...authenticator.challenges];

  @override
  Future<AuthOutcome> authenticate(RawRequest request, D dependencies) async {
    for (final authenticator in authenticators) {
      if (authenticator.recognises(request)) return authenticator.authenticate(request, dependencies);
    }
    return Anonymous(challenges: challenges);
  }

  @override
  String toString() => 'AnyOf(${authenticators.join(', ')})';
}
