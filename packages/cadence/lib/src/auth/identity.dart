/// The identity of an authenticated caller.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// The caller that an authenticator found. Each authenticator makes the same type, for each provider.
final class Identity {
  /// Makes the identity of the caller [subject], which the [issuer] authenticated with a credential of the [kind].
  const Identity({
    required this.subject,
    required this.issuer,
    required this.kind,
    this.scopes = const {},
    this.tenant,
    this.authenticatedAt,
    this.claims = const {},
    this.user,
  });

  /// The subject: the `sub` claim of a token, `key:<keyId>` for an API key, or `webhook:<provider>` for a webhook.
  final String subject;

  /// The system that authenticated the caller, for example the URL of a token issuer.
  final String issuer;

  /// The kind of credential. The engine compares it with `Endpoint.access.credentials`.
  final CredentialKind kind;

  /// The scopes of the credential. The engine compares them with `Endpoint.access.scopes`.
  final Set<String> scopes;

  /// The tenant of the caller, from a claim that the authenticator reads, or `null`.
  final String? tenant;

  /// The time of the authentication (`auth_time`), or `null`. The engine compares it with `Endpoint.access.freshAuth`.
  final DateTime? authenticatedAt;

  /// The other claims of the credential. The trace redacts them.
  final Map<String, Object?> claims;

  /// The user of the app that the authenticator found for the [subject], or `null`. Read it with [userAs].
  final Object? user;

  /// Gives the [user] as a [T].
  ///
  /// If there is no user, the result is a `Fail` with `IdentityUnresolvable` (403). If the user is not a [T], the
  /// result is a `Fail` with an `Unexpected` issue (500), because the code of the app has an error. This method does
  /// not throw.
  Checked<T> userAs<T>() => switch (user) {
    final T value => Pass(value),
    null => Fail(Issues.single(const IdentityUnresolvable())),
    final other => Fail(
      Issues.single(
        Unexpected(StateError('The user of "$subject" is a ${other.runtimeType}, not a $T.'), StackTrace.current),
      ),
    ),
  };

  /// Shows the subject, the issuer and the kind. It does not show the claims, because they can contain personal
  /// data.
  @override
  String toString() => 'Identity($subject, ${kind.name}, $issuer)';
}
