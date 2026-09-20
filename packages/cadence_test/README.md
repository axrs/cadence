# cadence_test

Test tools for cadence. Mocks, fakes, matchers and conformance suites.

Use this package only in tests.
Do not import `treble` in this package.

Status: **pre-release**. The API can change. The vocabulary follows the mocks of [treble](https://github.com/axrs/treble).

## The recording mock: `MkQueue`

`MkQueue<Q, A>` mocks any dependency. `Q` is the type of a call, and `A` is the type of an answer.

| Member | What it does |
|---|---|
| `next(reply, condition:, count:)` | Adds an answer. The first answer whose `condition` matches the call wins. `count: null` has no limit. |
| `reply(call)` | Gives the answer for a call, and records the call. A fake calls it. |
| `take({answer})`, `takeAll({answer})` | Remove recorded calls, in the order of the calls. `answer` matches the value that the call got. |
| `queries`, `unused` | The calls not taken yet, and the uses of answers that are left. |
| `verifyAllUsed()`, `allAnswersUsed` | Check that the test used each answer. |
| `describe()`, `debugPrint()`, `verboseLog` | Show the answers and the calls. |

A call with no answer does not throw. It gives a `Fail` with `Unexpected` (`MkNoMatch.fail`), as a server gives a 500.

The answers are `MkReply.value`, `MkReply.pass`, `MkReply.fail`, `MkReply.later`, `MkReply.compute` and `MkReply.throws`. Use `MkReply.throws` only to test the safety net: a real dependency returns a failure as a value.

## The app in a test: `MkApp`

`MkApp` makes the app with `App.build`, and sends each `MkRequest` through the full engine. If the build fails, the
test fails, and the message lists every startup issue.

```dart
final app = MkApp(routes: [GetProductHandler.route], dependencies: ShopDeps.fake(products: store));
final res = await app.send(MkRequest.get('/products/prd_1'));
expect(res, allOf(hasStatus(200), hasContract(OutgoingProduct.contract)));
```

The root and the request dependencies are the same `dependencies`. `MkApp.logs` keeps the log lines of the app.

### The unit of work in a test: `FakeUnitOfWork`

Give a `FakeUnitOfWork` to `MkApp(work:)`. Its `log` records each step, and `verify()` checks the scope of each work.

```dart
final work = FakeUnitOfWork<ShopDeps>();
final app = MkApp(routes: routes, dependencies: deps, work: work);
await app.send(MkRequest.get('/products/prd_1'));
expect(work.log, ['begin#1', 'commit#1']);
expect(work.verify(), isPass());
```

If a `Mk*` store gets a call after the work of its request closed, `MkQueue` uses no answer. The call gives a `Fail`
with `StoreCalledOutsideWork`, and `verify()` lists it. Give each queue a `name`, so that the issue names the store.

## Requests, responses and matchers

`MkRequest` builds a request, and `MkResponse.read` reads the response of an `App` one time.

| Matcher | Matches an `MkResponse` with |
|---|---|
| `hasStatus(statusOrMatcher)` | The status. A message for a problem also shows its issues. |
| `hasData(expected)` | The decoded Data. It compares Data, not bytes, so JSON and CBOR give the same result. |
| `hasContract(contract, [valueMatcher])` | Data that parses with the public contract, and a value that matches. |
| `hasHeader(name, valuesMatcher)` | The values of a header, as a `List<String>`. `Content-Type` comes from the body. |
| `hasIssue(code:, kind:, source:, pointer:, hint:, params:)` | One issue that matches. It also matches an `Issue`, `Issues`, or the Data of an issue in a problem. |
| `hasOnlyIssues([...])` | Exactly these issues, in any order. It also matches `Issues`. |
| `hasProblem(status:, issues:)` | A problem body. The `issues` matcher gets the issues as Data. |

`isPass([valueMatcher])` and `isFail([issuesMatcher])` match a `Checked`.

The trace matchers accept a `DecisionTrace` or an `MkResponse`:

| Matcher | Matches a trace that |
|---|---|
| `visited([...])` | Visited these nodes in this order. Other nodes can come between them. |
| `haltedAt(node)` | Ended at this node, which decided the status. |
| `hasNote(key, [value])` | Has a note with this key and, if you give it, a value that matches. |

```dart
final res = await MkResponse.read(await app.handle(MkRequest.get('/products/prd_1').toRaw().valueOrNull!));
expect(res, allOf(hasStatus(200), hasContract(Product.contract), hasHeader('x-request-id', isNotEmpty)));
```

## Adapter conformance

Each runtime adapter runs the same suite. Implement `AdapterUnderTest`, and call `runAdapterConformance` in a test file:

```dart
void main() => runAdapterConformance('ShelfAdapter', ShelfAdapterUnderTest.new);
```

The suite starts the adapter with `conformanceApp()`, an app that echoes each request. It sends each request of
`conformanceCases` directly to `App.handle` and through the adapter. The two responses must be identical, apart from
the request id and the `transportHeaders` of the adapter.

## The hand-written fake pattern

A fake for an interface needs no code generation. Write it in four steps. [example/fake_pattern.dart](example/fake_pattern.dart) has the full code, and runs with `dart test example/fake_pattern.dart`.

**1. One call class for each method.** Put them under a sealed class, so a condition can match one method with `isA<FindProduct>()`. Give each call a `toString`, because `describe()` shows it.

```dart
sealed class ProductStoreCall {}

final class FindProduct extends ProductStoreCall {
  FindProduct(this.id);
  final String id;

  @override
  String toString() => 'FindProduct($id)';
}
```

**2. The recording mock, `Mk*`.** Each method gives its call to a queue. One queue has one answer type, so a store whose methods have different answer types has one queue for each type.

```dart
final class MkProductStore implements ProductStore {
  final finds = MkQueue<ProductStoreCall, Checked<Product?>>();
  final saves = MkQueue<ProductStoreCall, Checked<void>>();

  @override
  Future<Checked<Product?>> findById(String id) => finds.reply(FindProduct(id));

  @override
  Future<Checked<void>> save(Product product) => saves.reply(SaveProduct(product));
}
```

**3. The simple fake, `Fake*`.** An in-memory store with no recording, for tests that do not examine the calls. It can take seed data in its constructor. A `Fake*.handler(fn)` constructor that gives each call to a function is optional.

```dart
final class FakeProductStore implements ProductStore {
  FakeProductStore([Iterable<Product> seed = const []]) : products = {for (final p in seed) p.id: p};

  final Map<String, Product> products;

  @override
  Future<Checked<Product?>> findById(String id) async => Pass(products[id]);

  @override
  Future<Checked<void>> save(Product product) async {
    products[product.id] = product;
    return Checked.ok;
  }
}
```

**4. The test.** Add the answers, run the code, read the calls, and check that every answer was used.

```dart
final store = MkProductStore();
store.finds.next(MkReply.pass(const Product('p1', 'Old')), condition: isA<FindProduct>());
store.saves.next(MkReply.pass(null));

expect(await rename(store, 'p1', 'New'), isA<Pass<void>>());

final saved = store.saves.take().valueOrNull! as SaveProduct;
expect(saved.product.name, 'New');
expect(store.finds, allAnswersUsed);
expect(store.saves, allAnswersUsed);
```

Rules:

- A fake implements the interface of the app. It does not extend the real class.
- A fake returns failures as values (`MkReply.fail`), as the real dependency does. It does not throw.
- A test names only the answers that it needs. A `D.fake({...})` constructor of the app's dependencies fills the rest with `Fake*` stores.
- `allAnswersUsed` finds answers that the code does not need. Use it at the end of each test that uses an `Mk*`.

An optional `@mk` generator, which makes the call classes and the `Mk*` and `Fake*` classes from an interface, comes later.
