/// Authentication presets for cadence.
///
/// The presets are:
///
/// - `BearerJwtAuthenticator` and `Oidc`, for JWTs.
/// - `ApiKeyAuthenticator` and `ApiKeyIssuer`, for API keys.
/// - `BasicAuthenticator` and `PasswordHasher`, for HTTP Basic.
/// - `AnyOf`, for more than one kind of credential.
///
/// The test helpers are in `package:cadence_auth/testing.dart`.
library;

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
