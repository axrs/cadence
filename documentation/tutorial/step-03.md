# Step 3: Create a resource

Add `POST /products`: a JSON body with rules, a `201` with `Location`, and an issue of your own domain for a name
that is taken. This page describes cadence 0.1, a pre-release.

At the start you have [step 2](step-02.md): a service that reads products. At the end a client can create one.

## The files

<!-- files: step_03 -->
| File | Change | What it has |
|---|---|---|
| `pubspec.yaml` | Changed | The description of the step |
| `lib/contracts/products.dart` | Changed | `IncomingCreateProduct`, the issue `ProductNameTaken` and the endpoint `CreateProduct` |
| `lib/service/product_store.dart` | Changed | `ProductStore.create` |
| `lib/service/handlers.dart` | Changed | `CreateProductHandler` |
| `lib/service/app.dart` | Changed | The new route |
| `test/create_product_test.dart` | New | The tests of `CreateProduct` |
| `test/memory_store_test.dart` | New | A test that a new product does not replace a product of the seed |
| `test/contracts/v1.snapshot.json` | Changed | The snapshot, with the new endpoint |

## The body and its issue

A body is read like a query, but with an `ObjectRule`: each field has a rule, and the issues of all fields come
together. `BodyRule.required` makes a request with no body an issue.

A name that is taken is not a broken rule of the request: the request is correct, but it conflicts with the
products that the shop has. That is a **domain issue**, a class of your own with a stable code and a status:

<!-- sample: ../../examples/tutorial/step_03/lib/contracts/products.dart#create -->
```dart
/// The body of a request to create a product.
final class IncomingCreateProduct {
  /// Makes the request.
  const IncomingCreateProduct({required this.name, required this.priceCents});

  /// The name. It must be unique in the shop.
  final String name;

  /// The price in cents.
  final int priceCents;

  /// The contract of the request. The request must have a body.
  static const contract = RequestContract<IncomingCreateProduct>(
    name: 'IncomingCreateProduct',
    read: _read,
    body: .required,
  );

  /// The rule of the body: a JSON object with the fields of a product.
  static const _body = ObjectRule<IncomingCreateProduct>(_readBody);

  static Checked<IncomingCreateProduct> _read(RequestReader r) {
    final body = r.body(_body);
    return r.build(() => body.value);
  }

  /// Reads the fields of the body. An issue of a field has its pointer, for example `/body/priceCents`.
  static Checked<IncomingCreateProduct> _readBody(ObjectReader f) {
    final name = f.required('name', ProductRules.name);
    final priceCents = f.required('priceCents', ProductRules.priceCents);
    return f.build(() => IncomingCreateProduct(name: name.value, priceCents: priceCents.value));
  }
}

/// An other product already has the name.
final class ProductNameTaken extends DomainIssue {
  /// Makes the issue for the [name].
  const ProductNameTaken(this.name);

  /// The public description of this kind: its code and its status.
  static const info = IssueInfo<ProductNameTaken>('shop.product_name_taken', status: 409);

  /// The name that is not free.
  final String name;

  @override
  IssueInfo<ProductNameTaken> get descriptor => info;

  @override
  Map<String, Object?> get params => {'name': name};
}

/// `POST /products`: creates a product.
///
/// The response is `201` with the product and its `Location`. If the name is taken, the response is `409`.
const createProduct = Endpoint<IncomingCreateProduct>.post(
  '/products',
  name: 'CreateProduct',
  incoming: IncomingCreateProduct.contract,
  authentication: .none,
  // A `POST` must say what a client can do when it sends the request again. Step 7 adds keys.
  idempotency: Idempotency.notApplicable(reason: 'a request with the same name again gives 409'),
  description: 'Create a product.',
  responses: {
    201: ResponseSpec.of(OutgoingProduct.contract, headers: {'location'}),
  },
  issues: {ProductNameTaken.info},
);
```

The endpoint lists the issue in `issues`, so the OpenAPI document and the clients know about the 409. A `POST` also
says what happens when a client sends it again: `Idempotency.notApplicable` gives the reason for now. Step 7
changes it to keys.

## The store and the handler

The store checks the name, because only the store knows the other products. It gives the issue at the pointer of
the field:

<!-- sample: ../../examples/tutorial/step_03/lib/service/product_store.dart#create -->
```dart
@override
Future<Checked<Product>> create({required String name, required int priceCents}) async {
  if (_products.values.any((product) => product.name.toLowerCase() == name.toLowerCase())) {
    return Fail(Issues.single(ProductNameTaken(name), at: IssuePath.body / 'name'));
  }
  final product = Product(id: 'prd_${_next++}', name: name, priceCents: priceCents);
  _products[product.id] = product;
  return Pass(product);
}
```

The handler gives the issues of the store to `Reply.reject`, and the new product to `Reply.created` with its
`Location`:

<!-- sample: ../../examples/tutorial/step_03/lib/service/handlers.dart#create -->
```dart
/// Creates a product.
///
/// The reply is `201` with the product and its `Location`. If the store gives an issue, for example
/// [ProductNameTaken], the reply has the issue. The handler does not throw.
final class CreateProductHandler extends ActionHandler<IncomingCreateProduct> {
  /// Makes the handler with the store of the products.
  const CreateProductHandler(this._products);

  final ProductStore _products;

  /// The route of `CreateProduct`.
  static const route = Route<IncomingCreateProduct, ShopDeps>.of(createProduct, _create);

  static CreateProductHandler _create(ShopDeps deps) => CreateProductHandler(deps.products);

  @override
  Future<Reply> handle(IncomingCreateProduct incoming, RequestContext ctx) async =>
      switch (await _products.create(name: incoming.name, priceCents: incoming.priceCents)) {
        Fail(:final issues) => Reply.reject(issues),
        Pass(value: final product) => Reply.created(
          OutgoingProduct.contract.of(_outgoing(product)),
          location: Uri.parse('/products/${product.id}'),
        ),
      };
}
```

## Try it

```sh
curl -i -X POST http://localhost:8080/products \
  -H 'content-type: application/json' \
  -d '{"name": "Desk lamp", "priceCents": 100}'
```

The dev root already has a desk lamp, so the response is a 409:

```json
{
  "type": "about:blank",
  "title": "The request conflicts with the current state",
  "status": 409,
  "requestId": "req_1",
  "issues": [
    {
      "code": "shop.product_name_taken",
      "source": "body",
      "pointer": "/body/name",
      "message": "The request conflicts with the current state",
      "params": {"name": "Desk lamp"}
    }
  ]
}
```

The status of the problem comes from the issue. The message is the title of the status, because the issue has
no message of its own; to give it one, extend `EnglishIssueMessages`, as
[Checked, issues and problem responses](../concepts/checked-and-issues.md) shows.

## Check it

<!-- sample: ../../examples/tutorial/step_03/test/create_product_test.dart#test -->
```dart
void main() {
  late MkApp<ShopDeps> app;

  setUp(() {
    app = MkApp(
      routes: serviceRoutes,
      dependencies: ShopDeps.fake(
        products: InMemoryProductStore(const [Product(id: 'prd_1', name: 'Desk lamp', priceCents: 4500)]),
      ),
    );
  });

  test('CreateProduct gives 201 with the product and its Location, and GetProduct finds it', () async {
    final res = await app.send(MkRequest.post('/products', data: {'name': 'Floor lamp', 'priceCents': 12900}));
    expect(res, allOf(hasStatus(201), hasHeader('location', ['/products/prd_2'])));
    expect(res.data, {'id': 'prd_2', 'name': 'Floor lamp', 'priceCents': 12900});
    expect(await app.send(MkRequest.get('/products/prd_2')), hasStatus(200));
  });

  test('CreateProduct gives 409 if an other product has the name', () async {
    final res = await app.send(MkRequest.post('/products', data: {'name': 'DESK LAMP', 'priceCents': 100}));
    expect(res, allOf(hasProblem(status: 409), hasIssue(code: 'shop.product_name_taken', pointer: '/body/name')));
  });

  test('CreateProduct gives 422 with an issue for each bad field', () async {
    final res = await app.send(MkRequest.post('/products', data: {'priceCents': -1}));
    expect(res, hasProblem(status: 422));
    expect(
      res,
      hasOnlyIssues([
        hasIssue(code: 'cadence.required', pointer: '/body/name'),
        hasIssue(code: 'cadence.too_small', pointer: '/body/priceCents'),
      ]),
    );
  });

  test('CreateProduct gives 400 if the body is not JSON', () async {
    final res = await app.send(MkRequest.post('/products').header('content-type', 'application/json').raw([123]));
    expect(res, hasProblem(status: 400));
  });
}
```

Each test gets a new store in `setUp`, because a create changes the store. The last test sends a body that is not
JSON: the request cannot be read, so the status is 400, not 422.

```sh
cadence check
dart test
```

Next: [Step 4: Postgres and one transaction](step-04.md).
