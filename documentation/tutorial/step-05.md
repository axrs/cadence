# Step 5: Update and delete with ETags

Add `PUT` and `DELETE` for one product, with an `ETag` for each version, so that two clients cannot overwrite the
changes of the other client. This page describes cadence 0.1, a pre-release.

At the start you have [step 4](step-04.md): a client can create and read products. At the end it can change and
delete them, and a client with an old copy gets 412.

## The files

<!-- files: step_05 -->
| File | Change | What it has |
|---|---|---|
| `pubspec.yaml` | Changed | The description of the step |
| `lib/contracts/products.dart` | Changed | The `ETag` and the `304` of `GetProduct`, and the endpoints `UpdateProduct` and `DeleteProduct` |
| `lib/service/product_store.dart` | Changed | The version of a product, and `update` and `delete` |
| `migrations/V2__product_version.sql` | New | The column `version` |
| `lib/service/pg_product_store.dart` | Changed | `update` and `delete` on Postgres |
| `lib/service/handlers.dart` | Changed | Resource handlers for `GetProduct`, `UpdateProduct` and `DeleteProduct` |
| `lib/service/app.dart` | Changed | The new routes |
| `test/update_product_test.dart` | New | The tests of the ETags, `UpdateProduct` and `DeleteProduct` |
| `test/pg_product_store_test.dart` | Changed | A test of the update and the delete on Postgres |
| `test/contracts/v1.snapshot.json` | Changed | The snapshot, with the new endpoints |

## A version for each product

A product gets a version, which starts at 1 and goes up by one for each change. The `ETag` of a product is its id
and its version, for example `"prd_1.2"`. On Postgres the version is a column. A new migration file adds it to the
table of step 4, and the file of step 4 does not change:

<!-- sample: ../../examples/tutorial/step_05/migrations/V2__product_version.sql#version -->
```sql
-- The version of each product, for the ETags of step 5.
ALTER TABLE products ADD COLUMN version integer NOT NULL DEFAULT 1;
```

If your database has the files of step 4, Flyway applies only this file.

## The endpoints

`GetProduct` now documents its `ETag` and its `304`. `Endpoint.put` needs `If-Match` by default, and
`DeleteProduct` asks for it with `preconditions`:

<!-- sample: ../../examples/tutorial/step_05/lib/contracts/products.dart#update -->
```dart
/// A request to update a product: the id from the path, and the new fields from the body.
final class IncomingUpdateProduct {
  /// Makes the request.
  const IncomingUpdateProduct({required this.productId, required this.name, required this.priceCents});

  /// The id of the product.
  final String productId;

  /// The new name. It must be unique in the shop.
  final String name;

  /// The new price in cents.
  final int priceCents;

  /// The contract of the request. The request must have a body.
  static const contract = RequestContract<IncomingUpdateProduct>(
    name: 'IncomingUpdateProduct',
    read: _read,
    body: .required,
  );

  static Checked<IncomingUpdateProduct> _read(RequestReader r) {
    final productId = r.path('productId', ProductRules.id);
    final body = r.body(IncomingCreateProduct._body);
    return r.build(
      () => IncomingUpdateProduct(productId: productId.value, name: body.value.name, priceCents: body.value.priceCents),
    );
  }
}

/// `PUT /products/:productId`: replaces the name and the price of a product.
///
/// A `PUT` needs `If-Match` by default. If it has no `If-Match`, the response is `428`. If the tag is not current,
/// the response is `412`. Thus a client cannot overwrite a change that it did not see.
const updateProduct = Endpoint<IncomingUpdateProduct>.put(
  '/products/:productId',
  name: 'UpdateProduct',
  incoming: IncomingUpdateProduct.contract,
  authentication: .none,
  description: 'Replace the name and the price of a product.',
  responses: {
    200: ResponseSpec.of(OutgoingProduct.contract, headers: {'etag'}),
  },
  issues: {NotFound.info, PreconditionFailed.info, ProductNameTaken.info},
);

/// `DELETE /products/:productId`: deletes a product.
///
/// The request must have `If-Match` with the current tag. The response is `204`. After that, `GetProduct` gives
/// `404`.
const deleteProduct = Endpoint<String>.delete(
  '/products/:productId',
  name: 'DeleteProduct',
  incoming: RequestContract(name: 'IncomingDeleteProduct', read: _readGetProduct),
  authentication: .none,
  preconditions: .ifMatchRequired,
  description: 'Delete a product.',
  responses: {204: ResponseSpec.empty()},
  issues: {NotFound.info, PreconditionFailed.info},
);
```

`IncomingUpdateProduct` reads the id from the path and uses the body rule of `IncomingCreateProduct`, so the two
endpoints have the same rules for a name and a price.

## Resource handlers

A handler of one resource extends `ResourceHandler`. It does not compare the headers itself: it gives `load` and
`etag`, and the engine runs the steps of the decision diagram:

1. `load` finds the product. A missing product gives 404, and nothing else runs.
2. The engine compares `If-None-Match` and `If-Match` with `etag`. With no `If-Match` where one is needed, the
   response is 428; with an old tag, 412; for a `GET` with the current tag in `If-None-Match`, 304.
3. `handleFound` runs only when the preconditions pass.

<!-- sample: ../../examples/tutorial/step_05/lib/service/handlers.dart#get -->
```dart
/// Loads a product by its id, for each handler of one product.
///
/// If the store fails, the lookup has the issues of the store. If there is no product with the id, the lookup is
/// missing, and the response is `404`.
Future<Lookup<Product>> _load(ProductStore products, String id) async => switch (await products.findById(id)) {
  Fail(:final issues) => Lookup.failed(issues),
  Pass(value: null) => Lookup.missing(kind: NotFound('product', id: id)),
  Pass(value: final product?) => Lookup.found(product),
};

/// Gives the `ETag` of the [product]: its id and its version.
String _etag(Product product) => '"${product.id}.${product.version}"';

/// Gives one product, with its `ETag`.
///
/// The engine calls [load], then compares `If-None-Match` with [etag]. If the tag is the same, the response is
/// `304`, and [handleFound] does not run. The handler does not throw.
final class GetProductHandler extends ResourceHandler<String, Product> {
  /// Makes the handler with the store of the products.
  const GetProductHandler(this._products);

  final ProductStore _products;

  /// The route of `GetProduct`. The factory takes the store from the dependencies.
  static const route = Route<String, ShopDeps>.of(getProduct, _create);

  static GetProductHandler _create(ShopDeps deps) => GetProductHandler(deps.products);

  @override
  Future<Lookup<Product>> load(String incoming, RequestContext ctx) => _load(_products, incoming);

  @override
  String etag(Product resource) => _etag(resource);

  @override
  Future<Reply> handleFound(String incoming, Product resource, RequestContext ctx) async =>
      Reply.ok(OutgoingProduct.contract.of(_outgoing(resource)));
}
```

<!-- sample: ../../examples/tutorial/step_05/lib/service/handlers.dart#update -->
```dart
/// Replaces the name and the price of a product.
///
/// The engine calls [load], then compares `If-Match` with [etag]. If there is no `If-Match`, the response is `428`.
/// If the tag is different, the response is `412`, and [handleFound] does not run. The handler does not throw.
final class UpdateProductHandler extends ResourceHandler<IncomingUpdateProduct, Product> {
  /// Makes the handler with the store of the products.
  const UpdateProductHandler(this._products);

  final ProductStore _products;

  /// The route of `UpdateProduct`.
  static const route = Route<IncomingUpdateProduct, ShopDeps>.of(updateProduct, _create);

  static UpdateProductHandler _create(ShopDeps deps) => UpdateProductHandler(deps.products);

  @override
  Future<Lookup<Product>> load(IncomingUpdateProduct incoming, RequestContext ctx) =>
      _load(_products, incoming.productId);

  @override
  String etag(Product resource) => _etag(resource);

  @override
  Future<Reply> handleFound(IncomingUpdateProduct incoming, Product resource, RequestContext ctx) async {
    final changed = Product(
      id: resource.id,
      name: incoming.name,
      priceCents: incoming.priceCents,
      version: resource.version + 1,
    );
    return switch (await _products.update(changed)) {
      Fail(:final issues) => Reply.reject(issues),
      Pass(value: final product) => Reply.ok(
        OutgoingProduct.contract.of(_outgoing(product)),
        headers: Headers.of({'etag': _etag(product)}),
      ),
    };
  }
}

/// Deletes a product. The request must have `If-Match` with the current tag. The handler does not throw.
final class DeleteProductHandler extends ResourceHandler<String, Product> {
  /// Makes the handler with the store of the products.
  const DeleteProductHandler(this._products);

  final ProductStore _products;

  /// The route of `DeleteProduct`.
  static const route = Route<String, ShopDeps>.of(deleteProduct, _create);

  static DeleteProductHandler _create(ShopDeps deps) => DeleteProductHandler(deps.products);

  @override
  Future<Lookup<Product>> load(String incoming, RequestContext ctx) => _load(_products, incoming);

  @override
  String etag(Product resource) => _etag(resource);

  @override
  Future<Reply> handleFound(String incoming, Product resource, RequestContext ctx) async =>
      Reply.from(await _products.delete(resource), (_) => const Reply.noContent());
}
```

## A change between the read and the write

The engine compares the tag with the product that `load` read. An other request can change the product after that
read, so the store writes only if the version is still the one that the request read. On Postgres, the `WHERE` of
the `UPDATE` has the version, and no changed row means that the request lost:

<!-- sample: ../../examples/tutorial/step_05/lib/service/pg_product_store.dart#update -->
```dart
@override
Future<Checked<Product>> update(Product changed) => _run((tx) async {
  switch (await tx.execute(_nameTaken, parameters: {'name': changed.name, 'id': changed.id})) {
    case Fail(:final issues):
      return Fail(issues);
    case Pass(value: final rows) when rows.isNotEmpty:
      return Fail(Issues.single(ProductNameTaken(changed.name), at: IssuePath.body / 'name'));
    case Pass():
      break;
  }
  final parameters = {
    'id': changed.id,
    'name': changed.name,
    'price': changed.priceCents,
    'version': changed.version,
  };
  // No row changed: an other request changed the product after this request read it.
  return (await tx.execute(_update, parameters: parameters)).andThen(
    (rows) => rows.affectedRows == 0 ? Fail(Issues.single(const PreconditionFailed('If-Match'))) : Pass(changed),
  );
});
```

The store gives `PreconditionFailed`, the same issue as the engine, so the client gets 412 in both cases.

## Check it

<!-- sample: ../../examples/tutorial/step_05/test/update_product_test.dart#test -->
```dart
void main() {
  late MkApp<ShopDeps> app;

  setUp(() {
    app = MkApp(
      routes: serviceRoutes,
      deps: ShopDeps.fake(
        products: InMemoryProductStore(const [
          Product(id: 'prd_1', name: 'Desk lamp', priceCents: 4500),
          Product(id: 'prd_2', name: 'Floor lamp', priceCents: 12900),
        ]),
      ),
    );
  });

  MkRequest put(String id, Map<String, Object?> data) => MkRequest(HttpMethod.put, '/products/$id', data: data);

  test('GetProduct gives the ETag, and 304 if If-None-Match has it', () async {
    expect(await app.send(MkRequest.get('/products/prd_1')), hasHeader('etag', ['"prd_1.1"']));
    final again = await app.send(MkRequest.get('/products/prd_1').header('if-none-match', '"prd_1.1"'));
    expect(again, hasStatus(304));
  });

  test('UpdateProduct with the current ETag gives 200 and the next ETag', () async {
    final res = await app.send(
      put('prd_1', {'name': 'Desk lamp', 'priceCents': 3900}).header('if-match', '"prd_1.1"'),
    );
    expect(res, allOf(hasStatus(200), hasHeader('etag', ['"prd_1.2"'])));
    expect(res.data, {'id': 'prd_1', 'name': 'Desk lamp', 'priceCents': 3900});
  });

  test('UpdateProduct gives 428 with no If-Match, and 412 with an old ETag', () async {
    final data = {'name': 'Desk lamp', 'priceCents': 3900};
    expect(await app.send(put('prd_1', data)), hasProblem(status: 428));
    await app.send(put('prd_1', data).header('if-match', '"prd_1.1"'));
    expect(await app.send(put('prd_1', data).header('if-match', '"prd_1.1"')), hasProblem(status: 412));
  });

  test('UpdateProduct gives 409 if an other product has the name', () async {
    final res = await app.send(
      put('prd_1', {'name': 'Floor lamp', 'priceCents': 3900}).header('if-match', '"prd_1.1"'),
    );
    expect(res, hasIssue(code: 'shop.product_name_taken'));
  });

  test('DeleteProduct with the current ETag gives 204, and then GetProduct gives 404', () async {
    final res = await app.send(MkRequest(HttpMethod.delete, '/products/prd_2').header('if-match', '"prd_2.1"'));
    expect(res, hasStatus(204));
    expect(await app.send(MkRequest.get('/products/prd_2')), hasProblem(status: 404));
  });
}
```

```sh
cadence check
dart test
```

[Endpoints, routes and handlers](../concepts/handlers.md) describes the other answers of `load`, such as
`Lookup.gone` for 410 and `Lookup.moved` for a redirect.

Next: [Step 6: Authentication and permissions](step-06.md).
