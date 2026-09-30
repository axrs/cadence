/// Presets for identity providers. Each preset is a `BearerJwtAuthenticator` with the issuer, the keys and the
/// claims of one provider.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'bearer_jwt_authenticator.dart';
import 'http_jwks_fetch.dart';
import 'jwk.dart';
import 'jwks_cache.dart';
import 'jwt_verifier.dart';

/// The kind of Cognito token that an API accepts.
enum CognitoTokenUse {
  /// An access token. It has `client_id` and `scope`, and no `aud`.
  access,

  /// An ID token. Its `aud` is the client id.
  id,
}

/// Authenticates the tokens of an Amazon Cognito user pool.
///
/// The preset gets the issuer and the keys from the region and the user pool. It needs no discovery at the start.
///
/// | Check or `Identity` | From |
/// |---|---|
/// | issuer | `https://cognito-idp.<region>.amazonaws.com/<userPoolId>` |
/// | keys | `<issuer>/.well-known/jwks.json` |
/// | algorithm | `RS256` |
/// | audience | `client_id` for access tokens, `aud` for ID tokens. It must be one of the `clientIds` |
/// | token type | the claim `token_use` must be the `tokenUse` |
/// | `subject` | `sub` |
/// | `scopes` | `scope`, and `cognito:groups` if `groupsAsScopes` is `true` |
/// | `authenticatedAt` | `auth_time` |
///
/// If `clientIds` is empty, the preset accepts no token.
final class Cognito<D> extends BearerJwtAuthenticator<D> {
  /// Makes the preset. The [fetch] function gets the keys. The default uses HTTPS.
  Cognito({
    required String region,
    required String userPoolId,
    required Set<String> clientIds,
    CognitoTokenUse tokenUse = CognitoTokenUse.access,
    bool groupsAsScopes = false,
    super.resolveUser,
    super.tenantClaim,
    super.kindOf,
    super.realm,
    JwksFetch? fetch,
    JwksPolicy jwksPolicy = const JwksPolicy(),
    super.clock,
  }) : super(
         rules: JwtRules(
           issuer: issuerOf(region, userPoolId),
           audience: clientIds.isEmpty ? '' : clientIds.first,
           otherAudiences: clientIds.skip(1).toSet(),
           audienceClaim: tokenUse == CognitoTokenUse.access ? 'client_id' : 'aud',
           algorithms: const {JwsAlgorithm.rs256},
           type: JwtType.claim('token_use', tokenUse.name),
         ),
         jwks: JwksCache(
           Uri.parse('${issuerOf(region, userPoolId)}/.well-known/jwks.json'),
           fetch: fetch ?? httpJwksFetch(),
           policy: jwksPolicy,
           clock: clock,
         ),
         groupsClaim: groupsAsScopes ? 'cognito:groups' : null,
       );

  /// Gives the issuer of a user pool.
  static String issuerOf(String region, String userPoolId) => 'https://cognito-idp.$region.amazonaws.com/$userPoolId';
}

/// Authenticates the access tokens of an Auth0 tenant.
///
/// | Check or `Identity` | From |
/// |---|---|
/// | issuer | `https://<domain>/`, with the trailing slash of Auth0 |
/// | keys | `https://<domain>/.well-known/jwks.json` |
/// | algorithm | `RS256`, or the `algorithms` that you give |
/// | audience | `aud` must contain the `audience`, the identifier of the API in Auth0 |
/// | `subject` | `sub`, for example `auth0|abc` or `<client>@clients` for a machine |
/// | `scopes` | `scope` and the `permissionsClaim` (RBAC permissions) |
/// | `authenticatedAt` | `auth_time` |
///
/// A token of the client credentials flow has the claim `gty: client-credentials`. Its kind is
/// `CredentialKind.machine`, unless you give a `kindOf`.
final class Auth0<D> extends BearerJwtAuthenticator<D> {
  /// Makes the preset. The [fetch] function gets the keys. The default uses HTTPS.
  Auth0({
    required String domain,
    required String audience,
    String permissionsClaim = 'permissions',
    Set<JwsAlgorithm> algorithms = const {JwsAlgorithm.rs256},
    super.resolveUser,
    super.tenantClaim,
    CredentialKindOf? kindOf,
    super.realm,
    JwksFetch? fetch,
    JwksPolicy jwksPolicy = const JwksPolicy(),
    super.clock,
  }) : super(
         rules: JwtRules(issuer: 'https://$domain/', audience: audience, algorithms: algorithms),
         jwks: JwksCache(
           Uri.parse('https://$domain/.well-known/jwks.json'),
           fetch: fetch ?? httpJwksFetch(),
           policy: jwksPolicy,
           clock: clock,
         ),
         groupsClaim: permissionsClaim,
         kindOf: kindOf ?? machineIfClientCredentials,
       );

  /// Gives `CredentialKind.machine` for a token of the client credentials flow, and `CredentialKind.user` for
  /// the other tokens.
  static CredentialKind machineIfClientCredentials(Jwt jwt) =>
      jwt.claims['gty'] == 'client-credentials' ? CredentialKind.machine : CredentialKind.user;
}
