/// What an endpoint needs from the caller: authentication, access and preconditions.
library;

/// Whether an endpoint needs an authenticated caller. An endpoint has no default, so each endpoint states it.
enum Authentication {
  /// The caller must be authenticated. If not, the response is `401`.
  required,

  /// The caller can be anonymous or authenticated.
  optional,

  /// The endpoint does not authenticate the caller. The handler has no identity.
  none,
}

/// The kind of credential that authenticated a caller.
enum CredentialKind {
  /// A person, for example with a user token.
  user,

  /// A machine with no person behind it, for example with client credentials.
  machine,

  /// A caller with an API key.
  apiKey,

  /// A webhook provider, with a signed request.
  webhook,
}

/// The public access metadata of an endpoint. OpenAPI, the infrastructure exports and the documents read it.
///
/// The engine checks the [scopes], the [credentials] and [freshAuth] before the handler runs. The gates of the
/// handler check the [permissions] and the [feature]. Here, these two are documents only.
final class Access {
  /// Makes the access metadata.
  const Access({
    this.scopes = const {},
    this.credentials = const {},
    this.freshAuth,
    this.permissions = const {},
    this.feature,
  });

  /// No scopes, any credential, and no permissions.
  static const none = Access();

  /// The scopes that the identity must have, all of them. If one is missing, the response is `403`.
  ///
  /// The engine checks [scopes], [credentials] and [freshAuth] only for an authenticated caller. Thus an endpoint
  /// with one of them must have the authentication `required`. Else `App.build` gives an issue.
  final Set<String> scopes;

  /// The kinds of credential that can call the endpoint. If the set is empty, each kind can call it.
  final Set<CredentialKind> credentials;

  /// The maximum age of the authentication, or `null`. If the authentication is older, the response is `401`, and
  /// the client must authenticate again (RFC 9470).
  final Duration? freshAuth;

  /// The permissions of the app that the gates of the handler check, for example `refunds.create`.
  final Set<String> permissions;

  /// The paid feature that the gates of the handler check, or `null`.
  final String? feature;

  /// Whether this metadata has no requirements.
  bool get isNone =>
      scopes.isEmpty && credentials.isEmpty && freshAuth == null && permissions.isEmpty && feature == null;
}

/// The conditional headers that a request to an endpoint must have.
enum Preconditions {
  /// The request does not need a conditional header.
  none,

  /// The request must have `If-Match`. If not, the response is `428`.
  ifMatchRequired,

  /// The request must have `If-Match` or `If-Unmodified-Since`. If it has neither, the response is `428`.
  ifMatchOrUnmodifiedSinceRequired,
}
