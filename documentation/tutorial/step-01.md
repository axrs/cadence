# Step 1: A first endpoint and its test

Write one endpoint, `GET /products/:productId`, with its contract, its handler and its tests. This page describes
cadence 0.1, a pre-release.

The tutorial builds one service, a small shop, in eight steps. Each step is a folder in
[`examples/tutorial`](../../examples/tutorial/), and each folder passes `cadence check` and `dart test`. To
follow along, copy the folder of the step before.

The steps are not a project of [`cadence create`](../getting-started/first-service.md), which has two packages
and a namespace. A step is one package, and gives no namespace, so the codes of its issues start with `cadence`, for
example `cadence.required`. In a project of `cadence create my_notes`, the same codes start with the name of the
project: `my_notes.required`.

## The files

To keep the steps short, each step is one package, `tutorial_step_NN`, with two folders:

- `lib/contracts` has the public contracts. It imports only `cadence_contract`, so you can move it to a
  contracts package of its own, as in [the project layout](../getting-started/project-layout.md).
- `lib/service` has the store, the handlers and the app.

<!-- files: step_01 -->
| File | Change | What it has |
|---|---|---|
| `pubspec.yaml` | New | The package, with `cadence`, `cadence_contract` and `cadence_shelf` |
| `cadence.yaml` | New | The app and the roots for the `cadence` command |
| `bin/server.dart` | New | Serves the app with shelf |
| `lib/contracts/products.dart` | New | The rules of the fields, the contract of a product, and the endpoint `GetProduct` |
| `lib/service/product_store.dart` | New | `Product`, `ProductStore` and a store in memory |
| `lib/service/handlers.dart` | New | `GetProductHandler` |
| `lib/service/app.dart` | New | `ShopDeps`, the routes, `buildShopApp` and the roots |
| `test/products_test.dart` | New | The tests of `GetProduct` |
| `test/contracts_test.dart` | New | The snapshot test of the contracts |
| `test/contracts/v1.snapshot.json` | New | The snapshot that the test wrote |

## The contract

The rules of the fields come first. A rule checks one value, and its examples go to the OpenAPI document:

<!-- sample: ../../examples/tutorial/step_01/lib/contracts/products.dart#rules -->
```dart
/// The rules of the fields of a product.
abstract final class ProductRules {
  /// The public id of a product, for example `prd_1`.
  static const id = TextRule(
    maxLength: 36,
    pattern: r'^prd_[a-z0-9]{1,32}$',
    patternName: 'product id',
    examples: ['prd_1'],
  );

  /// The name of a product: 1 to 120 characters.
  static const name = TextRule(minLength: 1, maxLength: 120, examples: ['Desk lamp']);

  /// The price of a product in cents: 0 or more.
  static const priceCents = Integer(min: 0, examples: [4500]);
}
```

The contract of a response gives the fields of a product and how to read and write them. Each read, such as
`f.required('id', …)`, gives a `Field`: a box that gets the value if the field passes. `f.build` runs its function
only after every field passed, so `id.value` is safe there, and a bad object reports the issues of all its fields at
once. [Contracts](../concepts/contracts.md#an-object) explains more.

<!-- sample: ../../examples/tutorial/step_01/lib/contracts/products.dart#outgoing -->
```dart
/// A product in a response.
final class OutgoingProduct {
  /// Makes the product.
  const OutgoingProduct({required this.id, required this.name, required this.priceCents});

  /// The public id of the product.
  final String id;

  /// The name of the product.
  final String name;

  /// The price of the product in cents.
  final int priceCents;

  /// The contract of a product in a response.
  static const contract = Contract<OutgoingProduct>(
    name: 'OutgoingProduct',
    schema: ObjectRule(_read),
    toData: _toData,
  );

  static Checked<OutgoingProduct> _read(ObjectReader f) {
    final id = f.required('id', ProductRules.id);
    final name = f.required('name', ProductRules.name);
    final priceCents = f.required('priceCents', ProductRules.priceCents);
    return f.build(() => OutgoingProduct(id: id.value, name: name.value, priceCents: priceCents.value));
  }

  static Object? _toData(OutgoingProduct product) => {
    'id': product.id,
    'name': product.name,
    'priceCents': product.priceCents,
  };
}
```

The endpoint gives the method, the path, how to read the request, and the responses. The rule of the path parameter
checks the id before the handler runs:

<!-- sample: ../../examples/tutorial/step_01/lib/contracts/products.dart#get -->
```dart
/// Reads the id of the product from the path.
Checked<String> _readGetProduct(RequestReader r) {
  final productId = r.path('productId', ProductRules.id);
  return r.build(() => productId.value);
}

/// `GET /products/:productId`: gets one product.
///
/// If there is no product with the id, the response is `404`.
const getProduct = Endpoint<String>.get(
  '/products/:productId',
  name: 'GetProduct',
  incoming: RequestContract(name: 'IncomingGetProduct', read: _readGetProduct),
  authentication: .none,
  description: 'Get one product.',
  responses: {200: ResponseSpec.of(OutgoingProduct.contract)},
  issues: {NotFound.info},
);
```

## The store and the handler

The service keeps its own model of a product, apart from the contract. Today the products are in memory:

<!-- sample: ../../examples/tutorial/step_01/lib/service/product_store.dart#product -->
```dart
/// A product, as the service keeps it.
final class Product {
  /// Makes the product.
  const Product({required this.id, required this.name, required this.priceCents});

  /// The public id, for example `prd_1`.
  final String id;

  /// The name.
  final String name;

  /// The price in cents.
  final int priceCents;
}
```

<!-- sample: ../../examples/tutorial/step_01/lib/service/product_store.dart#store -->
```dart
/// Keeps the products.
abstract interface class ProductStore {
  /// Gives the product with the [id], or `null` if there is no product with the id.
  ///
  /// If the store fails, the result is a `Fail`. This method does not throw.
  Future<Checked<Product?>> findById(String id);
}

/// A [ProductStore] in memory.
final class InMemoryProductStore implements ProductStore {
  /// Makes the store with the [products].
  InMemoryProductStore([Iterable<Product> products = const []])
    : _products = {for (final product in products) product.id: product};

  final Map<String, Product> _products;

  @override
  Future<Checked<Product?>> findById(String id) async => Pass(_products[id]);
}
```

The handler gets the store through its constructor. Its route connects the endpoint to a factory that takes the
store from the dependencies. The handler returns a `Reply` for each result, and does not throw:

<!-- sample: ../../examples/tutorial/step_01/lib/service/handlers.dart#get -->
```dart
/// Gives one product.
///
/// If the store fails, the reply has the issues of the store. If there is no product with the id, the reply is
/// `404`. The handler does not throw.
final class GetProductHandler extends ActionHandler<String> {
  /// Makes the handler with the store of the products.
  const GetProductHandler(this._products);

  final ProductStore _products;

  /// The route of `GetProduct`. The factory takes the store from the dependencies.
  static const route = Route<String, ShopDeps>.of(getProduct, _create);

  static GetProductHandler _create(ShopDeps deps) => GetProductHandler(deps.products);

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (await _products.findById(incoming)) {
    Fail(:final issues) => Reply.reject(issues),
    Pass(value: null) => Reply.fail(NotFound('product', incoming)),
    Pass(value: final product?) => Reply.ok(OutgoingProduct.contract.of(_outgoing(product))),
  };
}
```

## The app

The dependencies are a class of your own. cadence does not look inside it:

<!-- sample: ../../examples/tutorial/step_01/lib/service/app.dart#deps -->
```dart
/// The dependencies that the route factories get.
final class ShopDeps {
  /// Makes the dependencies.
  const ShopDeps({required this.products});

  /// Makes the dependencies of a test. Each store that you do not give is an empty store in memory.
  factory ShopDeps.fake({ProductStore? products}) => ShopDeps(products: products ?? InMemoryProductStore());

  /// The store of the products.
  final ProductStore products;
}
```

<!-- sample: ../../examples/tutorial/step_01/lib/service/app.dart#routes -->
```dart
/// All routes of the service. Add the route of each new handler here.
const serviceRoutes = <Route<Object?, ShopDeps>>[GetProductHandler.route];
```

`buildShopApp` builds the app. It does no I/O, and if the configuration is wrong it gives a `Fail` with every
issue. `cadence check` calls it with `auth`, so it takes the parameter now:

<!-- sample: ../../examples/tutorial/step_01/lib/service/app.dart#build -->
```dart
/// Builds the app from the [root]. The runtimes, the tests and the `cadence` command use this function.
///
/// The function does no I/O. If the configuration has an error, the result is a `Fail` with all issues.
///
/// - [auth]: the authenticator. The routes of this step need none.
/// - [security]: the security policy. The default is strict. `cadence dev` gives a relaxed policy.
/// - [logs]: the log policy. `cadence dev` gives a text log.
Checked<SimpleApp<ShopDeps>> buildShopApp(
  ShopDeps root, {
  Authenticator<ShopDeps>? auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
  LogPolicy? logs,
}) => App.build(
  routes: serviceRoutes,
  root: root,
  work: const UnitOfWork.none(reason: 'the products are in memory'),
  authenticator: auth,
  security: security,
  observability: logs == null ? const Observability.stdout() : Observability(logs: logs),
);
```

`SimpleApp<ShopDeps>` is an app that gives the same `ShopDeps` to each request. `App.build` finds the type from the
`root` and the `routes`, so you do not write it in a function with a return type. In a local variable with no type,
for example `final app = App.build(...)` in a test, write the types: `App.build<ShopDeps, ShopDeps>(...)`. Else the
`strict-inference` of the analysis gives a warning, and Dart can find the wrong type of the dependencies. The products are in memory, so there is no transaction yet:
`UnitOfWork.none` says so. Without a `work`, the build gives a warning, so that an app with a database does not run
with no transaction by mistake. [Step 4](step-04.md) adds the transaction.

The roots make the dependencies for the commands and for `cadence dev`:

<!-- sample: ../../examples/tutorial/step_01/lib/service/app.dart#roots -->
```dart
/// Makes the root of the tooling commands, for example `cadence check`. It does no I/O.
ShopDeps toolingRoot() => ShopDeps.fake();

/// Makes the root of `cadence dev` and of `bin/server.dart`: a store in memory with one product.
ShopDeps devRoot() => ShopDeps(
  products: InMemoryProductStore(const [Product(id: 'prd_1', name: 'Desk lamp', priceCents: 4500)]),
);
```

`cadence.yaml` names the functions:

```yaml
app: package:tutorial_step_01/service/app.dart#buildShopApp
roots:
  tooling: package:tutorial_step_01/service/app.dart#toolingRoot
  dev: package:tutorial_step_01/service/app.dart#devRoot
```

## Try it

```sh
cadence dev
curl http://localhost:8080/products/prd_1
```

The response is `{"id": "prd_1", "name": "Desk lamp", "priceCents": 4500}`. For `/products/prd_9`, it is a 404
problem document.

## Check it

`MkApp` runs the app in memory. A test sends a request and checks the response, with no server:

<!-- sample: ../../examples/tutorial/step_01/test/products_test.dart#test -->
```dart
void main() {
  final app = MkApp(
    routes: serviceRoutes,
    dependencies: ShopDeps.fake(
      products: InMemoryProductStore(const [Product(id: 'prd_1', name: 'Desk lamp', priceCents: 4500)]),
    ),
  );

  test('GetProduct gives 200 with the product', () async {
    final res = await app.send(MkRequest.get('/products/prd_1'));
    expect(res, allOf(hasStatus(200), hasContract(OutgoingProduct.contract)));
    expect(res.data, {'id': 'prd_1', 'name': 'Desk lamp', 'priceCents': 4500});
  });

  test('GetProduct gives 404 if there is no product with the id', () async {
    expect(await app.send(MkRequest.get('/products/prd_9')), hasProblem(status: 404));
  });
}
```

`test/contracts_test.dart` calls `expectAppSnapshots(expectPass(buildShopApp(toolingRoot())))`. The check reads the
routes, the versions and the namespace from the app, the same as `cadence check`. The first run writes
`test/contracts/v1.snapshot.json` and fails, so that you look at the file before you commit it. After that, a
change to a contract that can break a client fails the test.

```sh
cadence check
dart test
```

Next: [Step 2: Validation and problem responses](step-02.md).
