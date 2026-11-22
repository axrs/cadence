# cadence_auth

Authentication presets for cadence: JWTs, OpenID Connect, API keys and HTTP Basic, with presets for Cognito, Auth0,
Firebase and Entra ID. This package is part of cadence 0.1, a pre-release.

## What it does

- **JWTs.** `JwtVerifier` checks the signature, the issuer, the audience and the time of a token.
  `BearerJwtAuthenticator` uses it for each request, with a cache of the keys of the issuer.
- **OpenID Connect.** `Oidc.discover` reads the configuration of an issuer before the server starts.
- **Presets.** `Cognito`, `Auth0`, `Firebase` and `EntraId` know the claims of each provider.
- **API keys.** `ApiKeyIssuer` makes keys and keeps only their hashes. `ApiKeyAuthenticator` checks them.
- **HTTP Basic.** `BasicAuthenticator` and `PasswordHasher`.
- **Browser sessions.** `Sessions` starts and ends a session with a new random id in a `__Host-` cookie, and keeps
  only the hash of the id in a `SessionStore`. `SessionAuthenticator` reads the cookie.
- **More than one kind.** `AnyOf` tries each authenticator that knows the credential of a request.
- **Local tokens.** `LocalIssuer` signs tokens for local development. `package:cadence_auth/testing.dart` has
  `MkIssuer`, which signs tokens for a test, and `expectJwtHardening`.

## Install

The package is not on pub.dev yet. Until it is, use a path dependency to a checkout of the cadence repository
(see [Installation](../../documentation/getting-started/installation.md)):

```yaml
dependencies:
  cadence_auth:
    path: ../cadence/packages/cadence_auth
```

When the package is on pub.dev, use `dart pub add cadence_auth`.

## Example

Make the authenticator of the server before `App.build`. If the discovery fails, the server does not start:

<!-- sample: ../../documentation/samples/lib/guides/authentication.dart#production -->
```dart
/// Makes the authenticator of the server for the OpenID Connect [issuer].
///
/// Call it in the root function, before `App.build`. If the discovery fails, the result is a `Fail`, and the
/// server does not start.
Future<Checked<Authenticator<ClubDeps>>> serverAuthenticator(Uri issuer, {JwksFetch? fetch}) async =>
    (await Oidc.discover<ClubDeps>(
      issuer: issuer,
      audience: 'https://api.club.example',
      resolveUser: resolveMember,
      fetch: fetch,
    ));
```

[example/README.md](example/README.md) has one more example. 

## Its place in the packages

- It depends on `cadence`, `cadence_contract`, `crypto` and `pointycastle`. The test helpers use `cadence_test`
  and `matcher`.
- An app gives an authenticator to `App.build`. The endpoints declare `Authentication.required`,
  `Authentication.optional` or `Authentication.none`.

`dart run tool/check_imports.dart` checks the rules of the packages. See
[Packages](../../documentation/reference/packages.md).

## Documentation

- [Authentication](../../documentation/guides/authentication.md) and [Permissions](../../documentation/guides/permissions.md)
- [Security](../../documentation/guides/security.md)
