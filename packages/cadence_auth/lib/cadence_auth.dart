/// Authentication presets for cadence.
///
/// ## JWTs and OpenID Connect
///
/// - [JwtVerifier] and [JwtRules]: check the signature, the issuer, the audience and the time of a token.
/// - [BearerJwtAuthenticator] and [JwksCache]: authenticate each request with a bearer token.
/// - [Oidc]: reads the configuration of an issuer before the server starts.
/// - [Cognito], [Auth0], [Firebase] and [EntraId]: the presets of the providers.
/// - [LocalIssuer]: signs tokens for local development.
///
/// ## API keys and passwords
///
/// - [ApiKeyIssuer] and [ApiKeyAuthenticator]: make API keys, keep only their hashes, and check them.
/// - [BasicAuthenticator] and [PasswordHasher]: HTTP Basic.
///
/// ## Browser sessions
///
/// - [Sessions] and [SessionCookie]: start, rotate and end a session, with the cookie of its id.
/// - [SessionAuthenticator]: authenticates each request with the cookie of a session.
///
/// ## More than one kind of credential
///
/// - [AnyOf]: tries each authenticator that knows the credential of a request.
///
/// The test helpers are in `package:cadence_auth/testing.dart`.
library;

// The library imports itself, so that the references in the comment above can name the exported types.
import 'cadence_auth.dart';

export 'src/any_of.dart';
export 'src/api_keys.dart';
export 'src/basic_authenticator.dart';
export 'src/bearer_jwt_authenticator.dart';
export 'src/http_jwks_fetch.dart';
export 'src/jwk.dart' hide decodeBase64Url;
export 'src/jwks_cache.dart';
export 'src/jwt_verifier.dart';
export 'src/local_issuer.dart';
export 'src/oidc.dart';
export 'src/passwords.dart';
export 'src/presets.dart';
export 'src/sessions.dart';
