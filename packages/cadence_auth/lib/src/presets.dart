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

/// Authenticates the ID tokens of Firebase Authentication.
///
/// | Check or `Identity` | From |
/// |---|---|
/// | issuer | `https://securetoken.google.com/<projectId>` |
/// | keys | the JWK set of `securetoken@system.gserviceaccount.com` at Google |
/// | algorithm | `RS256` |
/// | audience | `aud` must be the `projectId` |
/// | times | `exp`, `iat` and `auth_time` (not in the future) |
/// | `subject` | `sub`, the uid of the user |
/// | `scopes` | none by default; give a `scopesClaim` for a custom claim |
/// | `authenticatedAt` | `auth_time` |
final class Firebase<D> extends BearerJwtAuthenticator<D> {
  /// Makes the preset. The [fetch] function gets the keys. The default uses HTTPS.
  Firebase({
    required String projectId,
    super.scopesClaim = 'scope',
    super.resolveUser,
    super.tenantClaim,
    super.kindOf,
    super.realm,
    JwksFetch? fetch,
    JwksPolicy jwksPolicy = const JwksPolicy(),
    super.clock,
  }) : super(
         rules: JwtRules(
           issuer: 'https://securetoken.google.com/$projectId',
           audience: projectId,
           algorithms: const {JwsAlgorithm.rs256},
         ),
         jwks: JwksCache(keys, fetch: fetch ?? httpJwksFetch(), policy: jwksPolicy, clock: clock),
       );

  /// The location of the keys of Firebase ID tokens.
  static final keys = Uri.parse(
    'https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com',
  );
}

/// Authenticates the v2 access tokens of one Microsoft Entra ID tenant.
///
/// | Check or `Identity` | From |
/// |---|---|
/// | issuer | `https://login.microsoftonline.com/<tenantId>/v2.0` |
/// | keys | `https://login.microsoftonline.com/<tenantId>/discovery/v2.0/keys` |
/// | algorithm | `RS256` |
/// | audience | `aud` must be the `audience` (the application ID URI or the client id) or one of `otherAudiences` |
/// | `subject` | `sub`. The claim `oid` is in `Identity.claims` |
/// | `scopes` | `scp` (delegated scopes), and `roles` (app roles) if `rolesAsScopes` is `true` |
/// | kind | `CredentialKind.machine` if `idtyp` is `app`, else `CredentialKind.user` |
///
/// Multi-tenant applications (`common` and `organizations`) are not supported: the issuer is different for each
/// tenant.
final class EntraId<D> extends BearerJwtAuthenticator<D> {
  /// Makes the preset. The [fetch] function gets the keys. The default uses HTTPS.
  EntraId({
    required String tenantId,
    required String audience,
    Set<String> otherAudiences = const {},
    bool rolesAsScopes = false,
    super.resolveUser,
    super.tenantClaim,
    CredentialKindOf? kindOf,
    super.realm,
    JwksFetch? fetch,
    JwksPolicy jwksPolicy = const JwksPolicy(),
    super.clock,
  }) : super(
         rules: JwtRules(
           issuer: 'https://login.microsoftonline.com/$tenantId/v2.0',
           audience: audience,
           otherAudiences: otherAudiences,
           algorithms: const {JwsAlgorithm.rs256},
         ),
         jwks: JwksCache(
           Uri.parse('https://login.microsoftonline.com/$tenantId/discovery/v2.0/keys'),
           fetch: fetch ?? httpJwksFetch(),
           policy: jwksPolicy,
           clock: clock,
         ),
         scopesClaim: 'scp',
         groupsClaim: rolesAsScopes ? 'roles' : null,
         kindOf: kindOf ?? machineIfApp,
       );

  /// Gives `CredentialKind.machine` for an app-only token (`idtyp: app`), and `CredentialKind.user` for the others.
  static CredentialKind machineIfApp(Jwt jwt) =>
      jwt.claims['idtyp'] == 'app' ? CredentialKind.machine : CredentialKind.user;
}
