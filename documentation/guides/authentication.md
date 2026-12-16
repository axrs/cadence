# Authentication and identities

Find out who calls an endpoint: verify a token, a key or a session cookie, make an `Identity`, and give the
handler the user of the app.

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
Future<Checked<Object?>> resolveMember(String subject, ClubDeps deps) async => Pass(deps.members[subject]);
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

Give `touch:` to keep the time of the last use of a key. It runs at most one time a minute for each key, with the
deps of the request. If it gives a `Fail`, the request continues with a warning in the log, and the next request
writes the time again.

`Access` has more checks than scopes: `credentials` (the kinds of credential that can call), and `freshAuth` (the
maximum age of the sign-in). `permissions` and `feature` are for the gates of the handler; see [permissions](permissions.md).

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

## Browser sessions

A browser app, or a backend for a front end, signs the user in one time and then sends a cookie with each request.
The app does the sign-in itself (a password, or an OAuth flow with the provider) and then starts a session.
`Sessions` gives each session a new random id of 32 bytes, keeps only the SHA-256 hash of the id in a
`SessionStore`, and gives the id to the browser in the cookie `__Host-session` (see [Cookies](cookies.md)).
`SessionAuthenticator` reads the cookie of each request:

<!-- sample: ../samples/lib/guides/sessions.dart#setup -->
```dart
/// Makes the sessions and the app. A session ends after 30 minutes with no use, or 12 hours after the sign-in.
Checked<SimpleApp<PortalDeps>> buildPortal(SessionStore store, {Clock clock = const Clock.system()}) {
  final sessions = Sessions(store: store, clock: clock);
  return App.build(
    routes: portalRoutes,
    root: (sessions: sessions),
    authenticator: sessions.authenticator(),
    work: const UnitOfWork.none(reason: 'the sessions are in the store'),
    security: portalSecurity,
  );
}
```

The sign-in handler starts the session. `replacing: ctx.identity` removes the session that the browser had before,
so each sign-in gives a new id, and an id that an attacker put in the browser before the sign-in does not work:

<!-- sample: ../samples/lib/guides/sessions.dart#sign-in -->
```dart
/// Checks the password, then starts a session with a new id. The session keeps the token of the upstream service.
final class SignInHandler extends ActionHandler<IncomingSignIn> {
  /// Makes the handler.
  const SignInHandler(this.sessions);

  /// The sessions.
  final Sessions sessions;

  @override
  Future<Reply> handle(IncomingSignIn incoming, RequestContext ctx) async {
    // The app checks the password, or does the OAuth flow. This sample accepts one password.
    if (incoming.password != 'correct horse') return Reply.fail(const AuthenticationInvalid('password'));
    final started = await sessions.start(
      incoming.user,
      data: {'upstreamToken': 'tok_${incoming.user}'},
      replacing: ctx.identity,
    );
    return Reply.from(started, (started) => const Reply.noContent().cookie(started.cookie));
  }
}
```

The data of a session stays on the server, for example the token of an upstream service. Each value must be Data,
so that a store can write it as JSON. A handler reads it from the identity:

<!-- sample: ../samples/lib/guides/sessions.dart#me -->
```dart
/// Gives the name of the caller. The data of the session has the token for the upstream service.
final class MeHandler extends ActionHandler<void> {
  /// Makes the handler.
  const MeHandler();

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async {
    final identity = ctx.identity!;
    final token = identity.sessionData['upstreamToken'];
    return Reply.ok(_name.of('${identity.subject} ($token)'));
  }
}
```

The sign-out removes the session from the store and the cookie from the browser:

<!-- sample: ../samples/lib/guides/sessions.dart#sign-out -->
```dart
/// Removes the session from the store, and the cookie from the browser.
final class SignOutHandler extends ActionHandler<void> {
  /// Makes the handler.
  const SignOutHandler(this.sessions);

  /// The sessions.
  final Sessions sessions;

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async =>
      Reply.from(await sessions.end(ctx.identity), (cookie) => const Reply.noContent().cookie(cookie));
}
```

| Option of `Sessions` | Default | What it does |
|---|---|---|
| `store` | required | The `SessionStore`. `InMemorySessionStore` is for one instance and for tests |
| `cookie` | `SessionCookie()` | The cookie: the name `session` with the prefix `__Host-`, and the attributes of `SetCookie` |
| `idle` | 30 minutes | A session ends after this time with no use |
| `absolute` | 12 hours | A session ends this time after the sign-in, also if the browser uses it. The cookie has this `Max-Age` |
| `clock` | `Clock.system()` | The source of the time. A test gives a `MkClock` |

| `Sessions` method | What it does |
|---|---|
| `start(subject, data:, replacing:)` | Starts a session with a new id, and gives the id, the session and the cookie |
| `rotate(identity, data:)` | Gives a new id to the current session, for example after a second factor, and can replace the data |
| `end(identity)` | Removes the session, and gives the cookie that removes the id |
| `purge()` | Removes the sessions that ended. Run it from time to time, for example in a scheduled job |
| `withStore(store)` | Gives a copy of the sessions on another store, with the same cookie, ends and clock |

| Store | Package | Table |
|---|---|---|
| `InMemorySessionStore` | `cadence` | None. One instance, and tests |
| `PgSessionStore(pool, tx:)` | `cadence_sql` | `lib/sql/postgres/cadence_sessions.sql` |
| `SqliteSessionStore(database, tx:)` | `cadence_sqlite` | `lib/sql/sqlite/cadence_sessions.sql` |
| `DynamoSessionStore(client:, table:)` | `cadence_aws` | `DynamoSessionStore.tableDefinition`, with the TTL of `DynamoSessionStore.timeToLive` |

Each store keeps only the hash of the id, and passes `runSessionStoreConformance`. With no transaction, a store calls
its database outside the work of the request.

The authenticator and the handlers run inside the work of the request. To write the sessions in the transaction of
the request, give the deps of each request a copy from `sessions.withStore(store)` in `bind`, with a store of the
transaction. Then make the authenticator with `sessions.authenticator(storeOf: (deps) => deps.sessions.store)`, so
that it reads and touches the session in the same store. On SQLite, do this in each app that writes: see
[Browser sessions](../runtimes/sqlite.md#browser-sessions). On Postgres, do it too: a `PgSessionStore` with no
transaction takes a second connection from the pool, so a full pool makes the request wait, and a rollback does not
remove a new session. Give `PgSessionStore(root.pool, tx: tx)` in `bind`, the same way.

The identity of a session has the subject of the session, the kind `user`, `authenticatedAt` at the sign-in, and
`sessionData`. A request with no cookie, with an id that is not correct, or with a session that ended is
anonymous: a browser sends an old cookie with each request, so an old cookie does not refuse a public page. An
endpoint with `Authentication.required` gives `401`. `SessionAuthenticator` writes the time of the last use at
most one time a minute (`touchInterval`), so the idle end can be early by that time. If that write fails, the
request continues: the log gets a warning, and the trace gets the note `auth.warning`. A response that sets a
cookie gets `Cache-Control: no-store`, unless the handler gives its own `Cache-Control`.

A test signs in, sends the cookie with `MkRequest.cookie`, and moves the clock:

<!-- sample: ../samples/test/sessions_test.dart#test -->
```dart
final clock = MkClock(DateTime.utc(2026, 12, 13, 9));
final sessions = Sessions(store: InMemorySessionStore(), clock: clock);
final app = MkApp<PortalDeps>(
  routes: portalRoutes,
  deps: (sessions: sessions),
  authenticator: sessions.authenticator(),
  work: const UnitOfWork.none(reason: 'the sessions are in memory'),
  clock: clock,
  security: portalSecurity,
);

Future<String> signIn() async {
  final res = await app.send(MkRequest.post('/sign-in', data: {'user': 'ana', 'password': 'correct horse'}));
  final cookie = res.headers.first('set-cookie')!;
  return cookie.substring('__Host-session='.length, cookie.indexOf(';'));
}

MkRequest me(String id) => MkRequest.get('/me').cookie('__Host-session', id);

test('the cookie of the sign-in authenticates the caller', () async {
  final id = await signIn();
  expect(await app.send(me(id)), hasData('ana (tok_ana)'));
});

test('a session ends after 30 minutes with no use', () async {
  final id = await signIn();
  clock.advance(const Duration(minutes: 30));
  expect(await app.send(me(id)), hasIssue(code: 'cadence.authentication_required'));
});

test('a sign-out removes the session and the cookie', () async {
  final id = await signIn();
  final res = await app.send(MkRequest.post('/sign-out').cookie('__Host-session', id));
  expect(res, hasHeader('set-cookie', [startsWith('__Host-session=; Path=/; Max-Age=0;')]));
  expect(await app.send(me(id)), hasStatus(401));
});

test('a sign-out from a page of another site gets 403', () async {
  final id = await signIn();
  final res = await app.send(
    MkRequest.post('/sign-out').cookie('__Host-session', id).header('origin', 'https://evil.example'),
  );
  expect(res, allOf(hasProblem(status: 403), hasIssue(code: 'cadence.cross_site_request')));
  final admin = MkRequest.post(
    '/sign-out',
  ).cookie('__Host-session', id).header('origin', 'https://admin.portal.example');
  expect(await app.send(admin), hasStatus(204));
});
```

### Writes from another site

A browser sends the session cookie also with a form or a `fetch` that a page of another site makes. Thus the engine
refuses a write from another site (cross-site request forgery) with `403` and `cadence.cross_site_request`, at the
node `is_cross_site_write`, before the authenticator runs. The check applies to each request with a method that is
not safe (not `GET`, `HEAD`, `OPTIONS` or `TRACE`), to an endpoint with `Authentication.optional` or `required`,
whose authenticator reads a cookie (`SessionAuthenticator` does: it is `ReadsCookies`).

| The request has | Result |
|---|---|
| `Sec-Fetch-Site: same-origin` or `none` | Passes |
| `Origin` of the app, of `CrossSiteWrites.origins`, or of a CORS origin with `credentials: true` | Passes |
| `Sec-Fetch-Site: same-site` | Passes only with `CrossSiteWrites(sameSite: true)` |
| Another `Sec-Fetch-Site`, or another `Origin` (also `null`) | `403` |
| No `Sec-Fetch-Site` and no `Origin` | Passes: a browser sends one of them with each write, so the client is not a page |

Give the settings to `SecurityPolicy.strict(crossSite:)`:

<!-- sample: ../samples/lib/guides/sessions.dart#cross-site -->
```dart
/// The security policy of the portal. The engine refuses a write from another site to each endpoint that
/// authenticates with the session cookie. The admin site of the portal can also write.
const portalSecurity = SecurityPolicy.strict(crossSite: CrossSiteWrites(origins: {'https://admin.portal.example'}));
```

`CrossSiteWrites(exempt: {...})` names the endpoints with no check, for example the callback of an OpenID Connect
provider with `response_mode=form_post`, which gets a `POST` from the site of the provider. `App.build` fails for
an exempt name that is not a route, and for an origin that is not correct. The OpenAPI document does not list
`cadence.cross_site_request`, because it depends on the authenticator of the app, not on the endpoint.
`expectSecureDefaults` checks it on each such route (`SecureRule.crossSite`).

`runSessionStoreConformance` of `cadence_test` checks a store of your own, with a `SessionStoreUnderTest`:

<!-- sample: ../samples/test/sessions_test.dart#conformance -->
```dart
runSessionStoreConformance('InMemorySessionStore', () async => InMemorySessionStoreUnderTest());
```

## Local development

`cadence dev` and `cadence mock` use the authenticator of `auth.dev` in `cadence.yaml`. Without it, each caller is
anonymous, so a route that requires authentication answers `401`, and `cadence dev` says so when it starts.
`cadence dev --auth local` runs a local issuer and uses the function of `auth.local`, which gets the dev root and
the `LocalIssuer`. Get a token of that issuer with `cadence token --sub usr_ana --scope profile:read`.

## Tests

`MkIssuer` from `package:cadence_test/auth.dart` makes tokens, and `Oidc.forTest` verifies them with the real
code and no network:

<!-- sample: ../samples/test/authentication_test.dart#test -->
```dart
void main() {
  final issuer = MkIssuer(audience: 'https://api.club.example');
  final app = MkApp<ClubDeps>(
    routes: clubRoutes,
    deps: (members: {'usr_ana': const Member('Ana', 'gold')}),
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
- cadence does not issue tokens to users. `LocalIssuer` is for a local machine and tests only. For a browser, the
  app signs the user in and starts a session with `Sessions`.
- The check of a write from another site has no double-submit token. It trusts the headers `Sec-Fetch-Site` and
  `Origin`, which each current browser sends with a write. A very old browser sends neither, and then only
  `SameSite=Lax` keeps the cookie out of a `POST` from another site.
- `InMemorySessionStore` keeps the sessions of one instance, and loses them at a restart. For more than one
  instance, use a store in a database (see [Browser sessions](#browser-sessions)).
