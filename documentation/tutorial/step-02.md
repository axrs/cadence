# Step 2: Validation and problem responses

Add a search, `GET /products?q=lamp`, with a rule for each query parameter and a check of two parameters together.
See how cadence gives every issue of a request in one problem response. This page describes cadence 0.1, a
pre-release.

At the start you have [step 1](step-01.md): one endpoint, `GetProduct`. At the end the service can also search the
products by name and price.

## The files

<!-- files: step_02 -->
| File | Change | What it has |
|---|---|---|
| `pubspec.yaml` | Changed | The description of the step |
| `lib/contracts/products.dart` | Changed | `IncomingSearchProducts`, `OutgoingProductList` and the endpoint `SearchProducts` |
| `lib/service/product_store.dart` | Changed | `ProductStore.search` |
| `lib/service/handlers.dart` | Changed | `SearchProductsHandler` |
| `lib/service/app.dart` | Changed | The new route, and three products in the dev root |
| `test/search_products_test.dart` | New | The tests of `SearchProducts` |
| `test/contracts/v1.snapshot.json` | Changed | The snapshot, with the new endpoint |

## Rules for each parameter

The incoming contract reads each parameter with a rule. `query` gives `null` when the parameter is not there, and
`queryOr` gives a default. With `strictQuery: true`, a parameter that the contract does not know is an issue, so a
typo such as `?limt=5` does not pass without a word:

<!-- sample: ../../examples/tutorial/step_02/lib/contracts/products.dart#search -->
```dart
/// A search for products. Each parameter is in the query string, and each one is optional.
final class IncomingSearchProducts {
  /// Makes the search.
  const IncomingSearchProducts({this.text, this.minPriceCents, this.maxPriceCents, this.limit = 20});

  /// `?q=`: a text that the name must contain. Upper and lower case are the same.
  final String? text;

  /// `?minPriceCents=`: the lowest price.
  final int? minPriceCents;

  /// `?maxPriceCents=`: the highest price.
  final int? maxPriceCents;

  /// `?limit=`: the maximum number of products, from 1 to 50. The default is 20.
  final int limit;

  /// The contract of the search.
  static const contract = RequestContract<IncomingSearchProducts>(
    name: 'IncomingSearchProducts',
    read: _read,
    strictQuery: true,
  );

  /// The rule of `?q=`.
  static const textRule = TextRule(trim: true, minLength: 2, maxLength: 100);

  /// The rule of `?limit=`.
  static const limitRule = Integer(min: 1, max: 50);

  /// Reads each parameter. `build` gives the issues of all parameters together, not only the first issue.
  static Checked<IncomingSearchProducts> _read(RequestReader r) {
    final text = r.query('q', textRule);
    final minPriceCents = r.query('minPriceCents', ProductRules.priceCents);
    final maxPriceCents = r.query('maxPriceCents', ProductRules.priceCents);
    final limit = r.queryOr('limit', limitRule, 20);
    return r.build(
      () => IncomingSearchProducts(
        text: text.value,
        minPriceCents: minPriceCents.value,
        maxPriceCents: maxPriceCents.value,
        limit: limit.value,
      ),
    );
  }
}

/// The result of a search: the products, by name.
final class OutgoingProductList {
  /// Makes the result.
  const OutgoingProductList(this.items);

  /// The products.
  final List<OutgoingProduct> items;

  /// The contract of a search result.
  static const contract = Contract<OutgoingProductList>(
    name: 'OutgoingProductList',
    schema: ObjectRule(_read),
    toData: _toData,
  );

  static Checked<OutgoingProductList> _read(ObjectReader f) {
    final items = f.required('items', Many(OutgoingProduct.contract.schema, maxItems: 50));
    return f.build(() => OutgoingProductList(items.value));
  }

  static Object? _toData(OutgoingProductList list) => {
    'items': [for (final item in list.items) OutgoingProduct.contract.toData(item)],
  };
}

/// `GET /products`: searches the products.
///
/// If the request breaks a rule, the response is `422` with each issue.
const searchProducts = Endpoint<IncomingSearchProducts>.get(
  '/products',
  name: 'SearchProducts',
  incoming: IncomingSearchProducts.contract,
  authentication: .none,
  description: 'Search the products by name and price.',
  responses: {200: ResponseSpec.of(OutgoingProductList.contract)},
  issues: {Inconsistent.info},
);
```

`build` runs only when every parameter passed its rule. If one or more failed, it gives a `Fail` with the issues
of all of them. The endpoint lists `Inconsistent.info` in `issues`, because the handler can give it; the
OpenAPI document shows it.

## A check of two parameters

A rule checks one value. A check that needs two parameters goes in the handler, before it calls the store:

<!-- sample: ../../examples/tutorial/step_02/lib/service/handlers.dart#search -->
```dart
/// Searches the products.
///
/// The contract checks each parameter alone. The handler checks the parameters together: the lowest price must not
/// be more than the highest price. The handler does not throw.
final class SearchProductsHandler extends ActionHandler<IncomingSearchProducts> {
  /// Makes the handler with the store of the products.
  const SearchProductsHandler(this._products);

  final ProductStore _products;

  /// The route of `SearchProducts`.
  static const route = Route<IncomingSearchProducts, ShopDeps>.of(searchProducts, _create);

  static SearchProductsHandler _create(ShopDeps deps) => SearchProductsHandler(deps.products);

  @override
  Future<Reply> handle(IncomingSearchProducts incoming, RequestContext ctx) async {
    if ((incoming.minPriceCents, incoming.maxPriceCents) case (final min?, final max?) when min > max) {
      return Reply.reject(
        Issues.single(
          const Inconsistent(['minPriceCents', 'maxPriceCents'], 'min_above_max'),
          at: IssuePath.query / 'minPriceCents',
        ),
      );
    }
    final search = (
      text: incoming.text,
      minPriceCents: incoming.minPriceCents,
      maxPriceCents: incoming.maxPriceCents,
      limit: incoming.limit,
    );
    return switch (await _products.search(search)) {
      Fail(:final issues) => Reply.reject(issues),
      Pass(value: final products) => Reply.ok(
        OutgoingProductList.contract.of(OutgoingProductList([for (final product in products) _outgoing(product)])),
      ),
    };
  }
}
```

`Reply.reject` takes the issues. The issue has a pointer, `/query/minPriceCents`, so the client knows which
parameter to fix. The store gets a search that is already correct:

```dart
typedef ProductSearch = ({String? text, int? minPriceCents, int? maxPriceCents, int limit});
```

## The problem response

A request that breaks three rules gets one response with three issues:

```sh
curl 'http://localhost:8080/products?q=x&limit=500&color=red'
```

```json
{
  "type": "about:blank",
  "title": "The request cannot be processed",
  "status": 422,
  "requestId": "req_1",
  "issues": [
    {
      "code": "cadence.too_small",
      "source": "query",
      "pointer": "/query/q",
      "message": "Must be at least 2 characters",
      "params": {"measure": "length", "limit": 2, "inclusive": true},
      "received": "x"
    },
    {
      "code": "cadence.too_large",
      "source": "query",
      "pointer": "/query/limit",
      "message": "Must be at most 50",
      "params": {"measure": "value", "limit": 50, "inclusive": true},
      "received": "500"
    },
    {
      "code": "cadence.unknown_field",
      "source": "query",
      "pointer": "/query/color",
      "message": "Unknown field",
      "params": {"name": "color"}
    }
  ]
}
```

- `code` is stable: a client can depend on it. `message` is for people, and an app can translate it.
- `params` gives the values of the rule, so a client can write its own message.
- `received` is the value that the client sent. It is also there in production, so wrap a field that holds a
  secret in `SensitiveField` (see [Security](../guides/security.md#a-problem-sends-back-the-value-that-broke-a-rule)).
- The status is 422 because the request was read but breaks a rule. A request that cannot be read, such as JSON
  with a syntax error, gets 400.

[Checked, issues and problem responses](../concepts/checked-and-issues.md) explains the issues and the problem
document.

## Check it

The tests check the issues with `hasIssue` and `hasOnlyIssues`, by their code and their pointer:

<!-- sample: ../../examples/tutorial/step_02/test/search_products_test.dart#test -->
```dart
void main() {
  final app = MkApp(
    routes: serviceRoutes,
    deps: ShopDeps.fake(
      products: InMemoryProductStore(const [
        Product(id: 'prd_1', name: 'Desk lamp', priceCents: 4500),
        Product(id: 'prd_2', name: 'Floor lamp', priceCents: 12900),
        Product(id: 'prd_3', name: 'Desk chair', priceCents: 15900),
      ]),
    ),
  );

  test('SearchProducts gives the products with the text and in the prices, by name', () async {
    final res = await app.send(MkRequest.get('/products').query('q', 'lamp').query('maxPriceCents', 20000));
    expect(res, hasStatus(200));
    expect(res.data, {
      'items': [
        {'id': 'prd_1', 'name': 'Desk lamp', 'priceCents': 4500},
        {'id': 'prd_2', 'name': 'Floor lamp', 'priceCents': 12900},
      ],
    });
  });

  test('SearchProducts gives 422 with each bad parameter at one time', () async {
    final res = await app.send(MkRequest.get('/products').query('q', 'x').query('limit', 500).query('color', 'red'));
    expect(res, hasProblem(status: 422));
    expect(
      res,
      hasOnlyIssues([
        hasIssue(code: 'cadence.too_small', pointer: '/query/q'),
        hasIssue(code: 'cadence.too_large', pointer: '/query/limit'),
        hasIssue(code: 'cadence.unknown_field', pointer: '/query/color'),
      ]),
    );
  });

  test('SearchProducts gives 422 if the lowest price is more than the highest price', () async {
    final res = await app.send(MkRequest.get('/products').query('minPriceCents', 5000).query('maxPriceCents', 100));
    expect(
      res,
      allOf(hasProblem(status: 422), hasIssue(code: 'cadence.inconsistent', pointer: '/query/minPriceCents')),
    );
  });
}
```

A new endpoint does not break a client, so `expectContractSnapshots` writes the new snapshot and passes. Commit
the changed `test/contracts/v1.snapshot.json` with the code.

```sh
cadence check
dart test
```

Next: [Step 3: Create a resource](step-03.md).
