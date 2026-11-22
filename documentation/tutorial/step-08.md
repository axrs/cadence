# Step 8: Pagination and a container

List the catalog one page at a time, and run the service in a container. This page describes cadence 0.1, a
pre-release.

At the start you have [step 7](step-07.md). At the end `GET /catalog` gives the products by name, a page at a time,
with a signed cursor for the next page, and the service runs as one native program in a small container.

## The files

<!-- files: step_08 -->
| File | Change | What it has |
|---|---|---|
| `pubspec.yaml` | Changed | The description of the step |
| `lib/contracts/products.dart` | Changed | `IncomingListProducts`, its paging rules and `listProducts` |
| `lib/service/product_store.dart` | Changed | `ProductStore.list`, the sort columns, and the list in memory |
| `lib/service/pg_product_store.dart` | Changed | The list on Postgres, with a keyset |
| `lib/service/handlers.dart` | Changed | `ListProductsHandler` |
| `lib/service/app.dart` | Changed | The cursor keys in `ShopDeps` and in `buildShopApp`, and `serverRoot` |
| `bin/server.dart` | Changed | `serverRoot`, and the variables `CURSOR_KEY` and `HOST` |
| `Dockerfile` | New | The container: a native program in an empty image |
| `Dockerfile.dockerignore` | New | The files that the build of the container does not need |
| `test/list_products_test.dart` | New | The tests of the pages |
| `test/list_sort_test.dart` | New | A test that the list in memory follows the sort |
| `test/pg_product_store_test.dart` | Changed | A test of the pages on Postgres |
| `test/contracts/v1.snapshot.json` | Changed | The snapshot, with `ListProducts` |

## The paging rules

A list endpoint reads its page with `r.page(paging)`. The rules say the sorts, the default sort, the unique field
that breaks a tie, and the largest page:

<!-- sample: ../../examples/tutorial/step_08/lib/contracts/products.dart#list -->
```dart
/// The sorts of the catalog.
enum ListSort {
  /// By name, A to Z.
  name,
}

/// A request for one page of the catalog.
final class IncomingListProducts {
  /// Makes the request.
  const IncomingListProducts(this.page);

  /// The page: the limit, the sort and the cursor of the page before.
  final PageRequest<ListSort> page;

  /// The paging rules: a cursor, a sort by name, and 50 products at most for each page.
  ///
  /// The id breaks a tie between two products with the same sort value. A page has no link to the page before.
  static const paging = Paging<ListSort>.cursor(
    sorts: ListSort.values,
    defaultSort: 'name',
    tieBreaker: 'id',
    maxLimit: 50,
    prev: false,
  );

  /// The contract of the request.
  static const contract = RequestContract<IncomingListProducts>(name: 'IncomingListProducts', read: _read);

  static Checked<IncomingListProducts> _read(RequestReader r) {
    final page = r.page(paging);
    return r.build(() => IncomingListProducts(page.value));
  }
}

/// `GET /catalog`: lists the products, one page at a time.
///
/// The response has the products and the cursor of the next page, in the body and in the `Link` header.
final listProducts = Endpoint<IncomingListProducts>.get(
  '/catalog',
  name: 'ListProducts',
  incoming: IncomingListProducts.contract,
  authentication: .none,
  description: 'List the products, one page at a time.',
  responses: {200: ResponseSpec.page(OutgoingProduct.contract)},
);
```

A client gives `?limit=` (20 by default, 50 at most) and `?cursor=`. `ResponseSpec.page` documents the body, with
`items` and `page`, and the `Link` header. A limit over 50 gets 422 with `cadence.too_large` at `/query/limit`.

These are **cursor** pages. A cursor holds the sort values of the last product of the page, so the next page starts
after that product, also when other products were added. `Paging.offset` gives `?offset=` pages instead, for a
small table where a client must go to a page by its number.

## Keyset paging in the stores

`cadence_sql` gives `PgKeyset`. It changes the page request into the parts of a query: the `ORDER BY`, the condition
after the cursor, its parameters and the number of rows to read. The stores name a column for each sort:

<!-- sample: ../../examples/tutorial/step_08/lib/service/product_store.dart#columns -->
```dart
/// The column of each sort of the catalog, with the value of a product.
const listColumns = {ListSort.name: PgSortColumn<Product>('name', _nameOf)};

/// The column that breaks a tie: the id is unique.
const listTieBreaker = PgSortColumn<Product>('product_id', _idOf);

Object? _nameOf(Product product) => product.name;

Object? _idOf(Product product) => product.id;
```

The Postgres store puts the parts in its query, and `keyset.page` makes the page from the rows:

<!-- sample: ../../examples/tutorial/step_08/lib/service/pg_product_store.dart#list -->
```dart
@override
Future<Checked<Page<Product>>> list(PageRequest<ListSort> request) => _run(
  (tx) async => switch (PgKeyset.of(request, columns: listColumns, tieBreaker: listTieBreaker)) {
    Fail(:final issues) => Fail(issues),
    Pass(value: final keyset) => (await tx.execute(
      Sql.indexed(
        'SELECT product_id, name, price_cents, version FROM products '
        'WHERE ${keyset.boundary} ORDER BY ${keyset.orderBy} LIMIT ${keyset.fetch}',
        substitution: '?',
      ),
      parameters: keyset.params,
    )).map((rows) => keyset.page([for (final row in rows) _read(row)])),
  },
);
```

The query reads one row more than the limit. If that row is there, the page has a next page. The memory store does
the same sort and comparison in Dart. The handler only gives the page to `Reply.page`:

<!-- sample: ../../examples/tutorial/step_08/lib/service/handlers.dart#list -->
```dart
/// Gives one page of the catalog. The engine signs the cursor of the next page. The handler does not throw.
final class ListProductsHandler extends ActionHandler<IncomingListProducts> {
  /// Makes the handler with the store of the products.
  const ListProductsHandler(this._products);

  final ProductStore _products;

  /// The route of `ListProducts`.
  static final route = Route<IncomingListProducts, ShopDeps>.of(listProducts, _create);

  static ListProductsHandler _create(ShopDeps deps) => ListProductsHandler(deps.products);

  @override
  Future<Reply> handle(IncomingListProducts incoming, RequestContext ctx) async => Reply.from(
    await _products.list(incoming.page),
    (page) => Reply.page(OutgoingProduct.contract, page.map(_outgoing)),
  );
}
```

## The cursor key

The engine signs each cursor with a secret key, and refuses a cursor that it did not sign with 422 and
`cadence.invalid_cursor`. A client cannot change the values in a cursor. The cursor is signed, not encrypted, so
do not put a secret in a sort column.

`App.build` fails if a route has cursor paging and the app has no key. The key comes from the root:
`buildShopApp` gives `PagingPolicy(keys: root.cursorKeys)`. `bin/server.dart` reads it from the environment:

<!-- sample: ../../examples/tutorial/step_08/lib/service/app.dart#server-root -->
```dart
/// Makes the root of `bin/server.dart`. The environment gives the configuration:
///
/// - `CURSOR_KEY`: the secret key of the cursors, with 32 bytes or more. If it is not there, `App.build` fails.
/// - `DATABASE_URL`: the Postgres database. If it is not there, the store is in memory.
///
/// If the database is not available, the result is a `Fail`. This function does not throw.
Future<Checked<ShopDeps>> serverRoot() => _root([?Platform.environment['CURSOR_KEY']]);
```

Give a key of 32 bytes or more, for example from `openssl rand -base64 32`. To change the key, put the new key first
and keep the old key second until the old cursors expire, after 24 hours. `cadence dev` makes a random key if
`CURSOR_KEY` has no value, and the tests use a fixed key.

## The container

The `Dockerfile` compiles the server to one native program, and copies it to an empty image with only the runtime
files of the `dart` image. The tutorial packages resolve from the pub workspace of the repository, so build from the
root of the repository:

```sh
docker build -f examples/tutorial/step_08/Dockerfile -t tutorial-shop .
docker run --rm -p 8080:8080 \
  --read-only --cap-drop=ALL --security-opt=no-new-privileges \
  -e CURSOR_KEY="$(openssl rand -base64 32)" tutorial-shop
curl -i 'http://localhost:8080/catalog?limit=2'
```

The image sets `HOST=0.0.0.0`, so a client outside the container can connect. Give `DATABASE_URL` to use Postgres.
In your own project, which is not in a workspace, copy the package only and run `dart pub get` in it.

The container keeps the area of attack small:

| Part | What it does |
|---|---|
| `FROM scratch` | The image has only the program, the C library and the certificates for TLS: no shell, no package manager and no other program. It is smaller than a distroless image, about 19 MB |
| `USER 65534:65534` | The server runs as `nobody`, not as `root`. `root` owns the files of the image, so the server cannot change them |
| The digest after `dart:3.14.2` | Each build uses the same SDK. Change the tag and the digest together when you update Dart |
| `dart pub get --enforce-lockfile` | The build stops if a package does not agree with `pubspec.lock` |
| `Dockerfile.dockerignore` | `.env` files and keys do not go to the build, so they cannot go into a layer |
| `--read-only` | The server cannot write to the file system of the container. The shop writes no files |
| `--cap-drop=ALL` | The process has no Linux capabilities. The port 8080 is not a privileged port, so the server needs none |
| `--security-opt=no-new-privileges` | The process cannot get more privileges, for example from a `setuid` program |

Give the same settings to your orchestrator. In Kubernetes, they are `readOnlyRootFilesystem: true`,
`capabilities: {drop: [ALL]}`, `allowPrivilegeEscalation: false` and `runAsNonRoot: true` in the `securityContext`.
Give `CURSOR_KEY` and `DATABASE_URL` from a store of secrets, not in the image.

The image has the certificates of the certificate authorities and the files that DNS needs, so TLS and the names of
hosts work. It has no data for time zones: the local time is UTC, and the variable `TZ` has no effect. The service
uses UTC only, so this is not a problem. See [Containers](../runtimes/containers.md#time-zones) if your code needs
a local time.

> **Warning:** Do not deploy this container as it is. `bin/server.dart` uses `StaffAuthenticator`, which has fixed
> tokens. Replace it with a preset of `cadence_auth`, for example `BearerJwtAuthenticator`, before the service is
> on a network that other people use.

## Check it

<!-- sample: ../../examples/tutorial/step_08/test/list_products_test.dart#test -->
```dart
void main() {
  final app = MkApp(
    routes: serviceRoutes,
    authenticator: const StaffAuthenticator(),
    dependencies: ShopDeps.fake(
      products: InMemoryProductStore(const [
        Product(id: 'prd_1', name: 'Desk lamp', priceCents: 4500),
        Product(id: 'prd_2', name: 'Floor lamp', priceCents: 12900),
        Product(id: 'prd_3', name: 'Desk chair', priceCents: 15900),
        Product(id: 'prd_4', name: 'Bookcase', priceCents: 8900),
      ]),
    ),
  );

  List<Object?> names(MkResponse res) => [
    for (final item in (res.data! as Map)['items'] as List) (item as Map)['name'],
  ];

  String? next(MkResponse res) => ((res.data! as Map)['page'] as Map)['next'] as String?;

  test('ListProducts gives the products by name, two at a time, and the cursor of the next page', () async {
    final first = await app.send(MkRequest.get('/catalog').query('limit', '2'));
    expect(first, allOf(hasStatus(200), hasHeader('link', [contains('rel="next"')])));
    expect(names(first), ['Bookcase', 'Desk chair']);

    final second = await app.send(MkRequest.get('/catalog').query('limit', '2').query('cursor', next(first)!));
    expect(names(second), ['Desk lamp', 'Floor lamp']);
    expect(next(second), isNull);
  });

  test('a cursor that the app did not sign gets 422', () async {
    final res = await app.send(MkRequest.get('/catalog').query('cursor', 'not-a-cursor'));
    expect(res, allOf(hasProblem(status: 422), hasIssue(code: 'cadence.invalid_cursor', pointer: '/query/cursor')));
  });

  test('a limit over 50 gets 422', () async {
    final res = await app.send(MkRequest.get('/catalog').query('limit', '51'));
    expect(res, allOf(hasProblem(status: 422), hasIssue(code: 'cadence.too_large', pointer: '/query/limit')));
  });
}
```

The test on Postgres reads each page with a limit of 2 until there is no next page, and checks that each product
comes one time only.

```sh
cadence check
dart test
```

This is the last step. The [guides](../guides/README.md) explain each subject of the tutorial in more detail.
