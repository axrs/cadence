# Example

Use the generated mock in a test. Each call takes the next answer of the queue of its type:

<!-- sample: ../../../documentation/samples/test/packages/cadence_test_gen_test.dart#example -->
```dart
final store = MkProductStore();
store.mkProductOrNull.next(MkReply.pass(const Product('prd_1', 'Lamp')));

final app = MkApp(
  routes: shopRoutes,
  dependencies: ShopDeps(products: store),
);
expect(await app.send(MkRequest.get('/products/prd_1')), hasStatus(200));
expect(store, allAnswersUsed);
```

The names of the queues come from the answer types. See [the README](../README.md).
