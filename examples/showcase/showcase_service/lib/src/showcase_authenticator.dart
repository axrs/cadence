/// The authenticator of the showcase.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// Reads `Authorization: Bearer <token>`. A token that starts with `usr_` is the subject of a user.
///
/// A request with no header is anonymous. Each other token gives `401`. A real app uses `cadence_auth`. This class
/// does not throw.
final class ShowcaseAuthenticator<D> implements Authenticator<D> {
  /// Makes the authenticator.
  const ShowcaseAuthenticator();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, D dependencies) async =>
      switch (request.header('authorization')?.split(' ')) {
        null => const Anonymous(),
        ['Bearer', final token] when token.startsWith('usr_') => Authenticated(
          Identity(subject: token, issuer: 'showcase', kind: CredentialKind.user),
        ),
        _ => Refused(
          Issues.single(const AuthenticationInvalid('the token is not a showcase token')),
          challenges: const ['Bearer'],
        ),
      };
}
