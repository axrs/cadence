# Authentication and identities

Find out who calls an endpoint: verify a token or a key, make an `Identity`, and give the handler the user of the
app. This page describes cadence 0.1, a pre-release.

## When to use it

Use an authenticator when an endpoint needs to know the caller: to refuse an anonymous caller, to check scopes, or
to read the user in the handler. Each endpoint states its `authentication`, so a public endpoint says so too.

| `authentication` | No credential | A bad credential | A good credential |
|---|---|---|---|
| `Authentication.required` | 401 | 401 | The handler runs, with an identity |
| `Authentication.optional` | The handler runs, with no identity | 401 | The handler runs, with an identity |
| `Authentication.none` | The handler runs | The handler runs | The handler runs, with no identity |

## Setup

Say what the endpoint needs. The engine checks the scopes before the handler runs:

<!-- sample: ../samples/lib/guides/authentication.dart#endpoint -->
```dart
/// `GET /me`: gives the member of the caller.
///
/// The caller must have a token with the scope `profile:read`.
const getMe = Endpoint<void>(
  name: 'GetMe',
  method: HttpMethod.get,
  path: '/me',
  incoming: RequestContract<void>(name: 'IncomingGetMe', read: _readNothing),
  authentication: .required,
  access: Access(scopes: {'profile:read'}),
  responses: {200: ResponseSpec.of(Member.contract)},
);
```

Give the app an authenticator: `App.build(authenticator: …)`. `App.build` fails if a route needs a caller and the
app has none. For OpenID Connect, discover the issuer in the root function, before `App.build`:

<!-- sample: ../samples/lib/guides/authentication.dart#production -->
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

The authenticator verifies the signature, the issuer, the audience, the times and the algorithm of each token. Then
it makes an `Identity`. If you give `resolveUser`, it also finds the user of the app:

<!-- sample: ../samples/lib/guides/authentication.dart#resolve -->
```dart
/// Finds the member of the [subject] of a token. A subject with no member gets `403`.
Future<Checked<Object?>> resolveMember(ClubDeps deps, String subject) async => Pass(deps.members[subject]);
```

The handler reads the user with `ctx.userAs<T>()`, and the identity with `ctx.identity`:

<!-- sample: ../samples/lib/guides/authentication.dart#handler -->
```dart
/// Gives the member of the caller. The authenticator found the member, so the handler only reads it.
final class GetMeHandler extends ActionHandler<void> {
  /// Makes the handler.
  const GetMeHandler();

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async =>
      Reply.from(ctx.userAs<Member>(), (member) => Reply.ok(Member.contract.of(member)));
}
```

## The identity

| Field | What it has |
|---|---|
| `subject` | The caller, for example the `sub` of a token or `key:<keyId>` for an API key |
| `issuer` | Who vouched for the subject |
| `kind` | `CredentialKind.user`, `machine`, `apiKey` or `webhook` |
| `scopes` | The scopes of the credential. `Access.scopes` must all be in it |
| `tenant` | The tenant of the caller, from the `tenantClaim`, or `null` |
| `authenticatedAt` | When the caller signed in, from `auth_time` |
| `claims` | All the claims of the token |
| `user` | The user of the app from `resolveUser`, or `null` |

## Options

| Authenticator | Package | For |
|---|---|---|
| `Oidc.discover` | `cadence_auth` | A `BearerJwtAuthenticator` for an OpenID Connect issuer |
| `Cognito`, `Auth0`, `Firebase`, `EntraId` | `cadence_auth` | Presets for each provider: the issuer, the keys and the claims |
| `BearerJwtAuthenticator` | `cadence_auth` | A JWT with rules and keys that you give |
| `ApiKeyAuthenticator` | `cadence_auth` | Keys `sk_<environment>_<keyId>_<secret>`, stored as a hash |
| `BasicAuthenticator` | `cadence_auth` | `Authorization: Basic`. Only over HTTPS, and with a rate limit |
| `AnyOf` | `cadence_auth` | More than one kind of credential |
| Your own class | `cadence` | Implement `Authenticator<D>.authenticate(request, deps)` |

`BearerJwtAuthenticator` takes `scopesClaim` (`scope` by default), `groupsClaim`, `tenantClaim`, `kindOf` and
`realm`. An authenticator of your own gives an `AuthOutcome`: `Anonymous()`, `Authenticated(identity)` or
`Refused(issues)`. [Step 6 of the tutorial](../tutorial/step-06.md) has one.

To accept a JWT and an API key, use `AnyOf`:

<!-- sample: ../samples/lib/guides/authentication.dart#any-of -->
```dart
/// Accepts a JWT or an API key. The first authenticator that recognises the credential decides.
///
/// A bad JWT gets `401`. It does not go to the API keys, because a bad credential must not try a weaker method.
Authenticator<ClubDeps> jwtOrApiKey(BearerJwtAuthenticator<ClubDeps> jwt, ApiKeyLookup<ClubDeps> lookup) =>
    AnyOf<ClubDeps>([jwt, ApiKeyAuthenticator<ClubDeps>(lookup: lookup, environment: 'live')]);
```

`Access` has more checks than scopes: `credentials` (the kinds of credential that can call), and `freshAuth` (the
maximum age of the sign-in). `permissions` and `feature` are for the gates of the handler; see
declaring what an endpoint needs.

The engine checks `scopes`, `credentials` and `freshAuth` only for a caller with an identity. Thus an endpoint that
has one of them must use `Authentication.required`. If it uses `optional` or `none`, `App.build` fails with
`access_without_authentication`, because an anonymous caller would skip the checks that a signed-in caller gets.

## Issues and statuses

| Issue | Status | When |
|---|---|---|
| `cadence.authentication_required` | 401 | The endpoint needs a caller, and the request has no credential |
| `cadence.authentication_invalid` | 401 | The credential is not correct: a bad signature, an expired token, an unknown key |
| `cadence.insufficient_user_authentication` | 401 | The sign-in is older than `Access.freshAuth` |
| `cadence.insufficient_scope` | 403 | The identity does not have each scope of `Access.scopes` |
| `cadence.forbidden` | 403 | The kind of credential is not in `Access.credentials`, or a gate of the handler refused |
| `cadence.identity_unresolvable` | 403 | `resolveUser` gave no user for the subject |

A 401 has a `WWW-Authenticate` header, for example `Bearer error="invalid_token"`. An unknown key and a wrong secret
give the same response; only the [trace](../concepts/request-flow.md#a-trace) has the reason.

## Local development

`cadence dev` uses the authenticator of `auth.dev` in `cadence.yaml`. Without it, each caller is anonymous.
`cadence dev --auth local` runs a local issuer and uses the function of `auth.local`, which gets the dev root and
the `LocalIssuer`. Get a token of that issuer with `cadence token --sub usr_ana --scope profile:read`.

## Tests

`MkIssuer` from `package:cadence_auth/testing.dart` makes tokens, and `Oidc.forTest` verifies them with the real
code and no network:

<!-- sample: ../samples/test/authentication_test.dart#test -->
```dart
void main() {
  final issuer = MkIssuer(audience: 'https://api.club.example');
  final app = MkApp<ClubDeps>(
    routes: clubRoutes,
    dependencies: (members: {'usr_ana': const Member('Ana', 'gold')}),
    authenticator: Oidc.forTest(issuer, resolveUser: resolveMember),
    work: const UnitOfWork.none(reason: 'the members are in memory'),
  );

  MkRequest me(String token) => MkRequest.get('/me').bearer(token);

  test('a token with the scope gives the member of its subject', () async {
    final res = await app.send(me(issuer.token(sub: 'usr_ana', scopes: {'profile:read'})));
    expect(res, allOf(hasStatus(200), hasData({'name': 'Ana', 'plan': 'gold'})));
  });

  test('no token gives 401 with a challenge', () async {
    final res = await app.send(MkRequest.get('/me'));
    expect(res, allOf(hasProblem(status: 401), hasIssue(code: 'cadence.authentication_required')));
    expect(res, hasHeader('www-authenticate', [startsWith('Bearer')]));
  });

  test('an expired token gives 401, and a token without the scope gives 403', () async {
    final expired = issuer.token(sub: 'usr_ana', scopes: {'profile:read'}, expiresIn: const Duration(minutes: -5));
    expect(await app.send(me(expired)), hasIssue(code: 'cadence.authentication_invalid'));
    expect(await app.send(me(issuer.token(sub: 'usr_ana'))), hasIssue(code: 'cadence.insufficient_scope'));
  });

  test('a valid token of a subject with no member gives 403', () async {
    final res = await app.send(me(issuer.token(sub: 'usr_bob', scopes: {'profile:read'})));
    expect(res, allOf(hasProblem(status: 403), hasIssue(code: 'cadence.identity_unresolvable')));
  });

  discoveryTest();
}
```

`expectJwtHardening` from the same library checks that an authenticator refuses the frequent attacks on JWTs, for
example `alg: none`, `HS256` signed with the public key, a forged `kid` and an expired token.

## Limits

- The engine checks `scopes`, `credentials` and `freshAuth`. It does not check `permissions`; the handler does.
- `Oidc.discover` reads the discovery document one time. The keys refresh in the `JwksCache`, but a new issuer
  needs a restart.
- `EntraId` supports one tenant. The multi-tenant endpoints `common` and `organizations` are not supported.
- cadence does not issue tokens to users. `LocalIssuer` is for a local machine and tests only.

