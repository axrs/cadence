# Step 6: Authentication and permissions

Let anyone read the products, but only the staff change them, and only an admin delete them. This page describes
cadence 0.1, a pre-release.

At the start you have [step 5](step-05.md): every endpoint is open. At the end the writes need a bearer token with
the scope `products:write`, and a delete also needs the role `admin`.

## The files

<!-- files: step_06 -->
| File | Change | What it has |
|---|---|---|
| `pubspec.yaml` | Changed | The description of the step |
| `cadence.yaml` | Changed | The authenticator of `cadence dev` |
| `lib/contracts/products.dart` | Changed | The authentication, the scope and the permission of each write |
| `lib/service/staff.dart` | New | `StaffUser`, `StaffAuthenticator` and `devAuthenticator` |
| `lib/service/handlers.dart` | Changed | `DeleteProductHandler` refuses a user who is not an admin |
| `lib/service/app.dart` | Changed | The comment of `auth` in `buildShopApp` |
| `bin/server.dart` | Changed | The local server uses `StaffAuthenticator` |
| `test/staff_test.dart` | New | The tests of 401 and 403 |
| `test/products_test.dart` | Changed | The authenticator in `MkApp` |
| `test/search_products_test.dart` | Changed | The authenticator in `MkApp` |
| `test/create_product_test.dart` | Changed | The authenticator, and a token for each write |
| `test/update_product_test.dart` | Changed | The authenticator, and a token for each write |
| `test/pg_product_store_test.dart` | Changed | The authenticator, and a token for each write |
| `test/contracts_test.dart` | Changed | The authenticator of the app that the snapshot test builds |

## Who the caller is

An **authenticator** reads the credentials of a request and gives one of three outcomes: `Anonymous` for a request
with no credentials, `Refused` for credentials that are not correct, and `Authenticated` with an `Identity`. The
identity has the subject, the scopes and a user object of your own.

The tutorial uses fixed tokens, so you can try it with `curl`:

<!-- sample: ../../examples/tutorial/step_06/lib/service/staff.dart#user -->
```dart
/// The role of a member of the staff.
enum StaffRole {
  /// Can create and change products.
  editor,

  /// Can also delete products.
  admin,
}

/// A member of the staff. The app keeps it in `Identity.user`.
final class StaffUser {
  /// Makes the user [id] with the [role].
  const StaffUser(this.id, this.role);

  /// The id, for example `usr_editor`. It is also the subject of the identity.
  final String id;

  /// The role.
  final StaffRole role;
}
```

<!-- sample: ../../examples/tutorial/step_06/lib/service/staff.dart#authenticator -->
```dart
/// Finds the staff user of a bearer token in a fixed table.
///
/// A request with no `Authorization` header is anonymous. A token that is not in the table gives `401`. Each staff
/// user gets the scope `products:write`.
///
/// Warning: Do not use this authenticator in production. The tokens are fixed texts. Use it only on a local machine
/// and in tests.
final class StaffAuthenticator implements Authenticator<ShopDeps> {
  /// Makes the authenticator.
  const StaffAuthenticator();

  /// The staff user of each token.
  static const tokens = {
    'local-editor': StaffUser('usr_editor', .editor),
    'local-admin': StaffUser('usr_admin', .admin),
  };

  @override
  Future<AuthOutcome> authenticate(RawRequest request, ShopDeps dependencies) async {
    final header = request.header('authorization');
    if (header == null) return const Anonymous();
    final user = header.startsWith('Bearer ') ? tokens[header.substring(7)] : null;
    if (user == null) return Refused(Issues.single(const AuthenticationInvalid('the token is not known')));
    return Authenticated(
      Identity(
        subject: user.id,
        issuer: 'shop-local',
        kind: .user,
        scopes: const {'products:write'},
        user: user,
      ),
    );
  }
}

/// Gives the authenticator of `cadence dev`. The function does not use the [root].
Authenticator<ShopDeps> devAuthenticator(ShopDeps root) => const StaffAuthenticator();
```

In production, use a preset of `cadence_auth`, for example `BearerJwtAuthenticator`, which checks the signature,
the issuer, the audience and the time of a JWT. Only the authenticator changes: the endpoints and the handlers stay
the same. `buildShopApp` already takes `auth`; `cadence.yaml` gives `cadence dev` the authenticator of the dev root:

```yaml
auth:
  dev: package:tutorial_step_06/service/staff.dart#devAuthenticator
```

## What each endpoint needs

Each write says that it needs a caller, and which scope:

```dart
authentication: Authentication.required,
access: Access(scopes: {'products:write'}),
```

The engine checks both before the handler runs. A request with no caller gets 401 with `WWW-Authenticate`; a caller
without the scope gets 403. `GetProduct` and `SearchProducts` keep `Authentication.none`. If a route needs a caller
and the app has no authenticator, `App.build` fails, so a route cannot be open by mistake.

`cadence routes` shows the access of each route, and lists the routes that an anonymous caller can call:

```text
METHOD  PATH                   ENDPOINT        AUTH      SCOPES          IDEMPOTENCY
GET     /products/{productId}  GetProduct      none      -               -
GET     /products              SearchProducts  none      -               -
POST    /products              CreateProduct   required  products:write  not applicable: a request with the same name again gives 409
PUT     /products/{productId}  UpdateProduct   required  products:write  -
DELETE  /products/{productId}  DeleteProduct   required  products:write  -

Anonymous routes:
  GET /products/{productId} (none)
  GET /products (none)
```

## A permission in the handler

A scope says what a token may do. A rule of your domain, such as "only an admin deletes", goes in the handler.
`ensureAuthorized` runs before `load`, and a `Fail` gives 403:

<!-- sample: ../../examples/tutorial/step_06/lib/service/handlers.dart#authorize -->
```dart
/// Refuses a user who is not an admin with `403`. The engine calls this method before [load].
@override
Checked<void> ensureAuthorized(String incoming, RequestContext ctx) => switch (ctx.userAs<StaffUser>()) {
  Pass(value: StaffUser(role: StaffRole.admin)) => .ok,
  Pass() || Fail() => Fail(Issues.single(const Forbidden(permission: 'products.delete'))),
};
```

`DeleteProduct` lists `permissions: {'products.delete'}` in its `Access`. The engine does not check it: it is for
the OpenAPI document and for the reviews, and the handler is the check. A rule that needs the product, such as
"only the owner changes it", goes in `ensureAuthorizedFor`, which runs after `load`.

## Try it

```sh
cadence dev
curl -i -X POST http://localhost:8080/products -H 'content-type: application/json' \
  -d '{"name": "Floor lamp", "priceCents": 12900}'
curl -i -X POST http://localhost:8080/products -H 'content-type: application/json' \
  -H 'authorization: Bearer local-editor' -d '{"name": "Floor lamp", "priceCents": 12900}'
```

The first request gets 401, the second 201.

## Check it

`MkApp` takes the authenticator, and `MkRequest.bearer` adds the token:

<!-- sample: ../../examples/tutorial/step_06/test/staff_test.dart#test -->
```dart
void main() {
  final app = MkApp(
    routes: serviceRoutes,
    authenticator: const StaffAuthenticator(),
    dependencies: ShopDeps.fake(
      products: InMemoryProductStore(const [Product(id: 'prd_1', name: 'Desk lamp', priceCents: 4500)]),
    ),
  );
  final create = MkRequest.post('/products', data: {'name': 'Floor lamp', 'priceCents': 12900});
  final delete = MkRequest(HttpMethod.delete, '/products/prd_1').header('if-match', '"prd_1.1"');

  test('a caller with no token can read, but gets 401 for a write', () async {
    expect(await app.send(MkRequest.get('/products/prd_1')), hasStatus(200));
    expect(await app.send(create), hasProblem(status: 401));
  });

  test('a token that the authenticator does not know gets 401', () async {
    expect(await app.send(create.bearer('stolen')), hasProblem(status: 401));
  });

  test('an editor can create, but gets 403 for a delete', () async {
    expect(await app.send(create.bearer('local-editor')), hasStatus(201));
    final res = await app.send(delete.bearer('local-editor'));
    expect(res, allOf(hasProblem(status: 403), hasIssue(code: 'cadence.forbidden')));
  });

  test('an admin can delete', () async {
    expect(await app.send(delete.bearer('local-admin')), hasStatus(204));
  });
}
```

```sh
cadence check
dart test
```

Authentication presets in the design describes JWT, OIDC, API keys
and HTTP Basic.

Next: [Step 7: Idempotency keys and effects](step-07.md).
