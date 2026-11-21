# Step 7: Idempotency keys and effects

Let a client send a `POST` again without a second product, and announce each new product to the team after the
commit. This page describes cadence 0.1, a pre-release.

At the start you have [step 6](step-06.md). A client that loses the response of a `POST` cannot know if the product
exists. At the end the client sends the request again with the same `Idempotency-Key` and gets the first response,
and the team gets one message for each new product.

## The files

<!-- files: step_07 -->
| File | Change | What it has |
|---|---|---|
| `pubspec.yaml` | Changed | The description of the step |
| `lib/contracts/products.dart` | Changed | `Idempotency.optional()` for `CreateProduct` |
| `lib/service/effects.dart` | New | The event `ProductCreated` and the effects of the app |
| `lib/service/product_feed.dart` | New | `ProductFeed`, in memory and on the standard output |
| `lib/service/in_memory_key_store.dart` | New | An idempotency store in memory, for `cadence dev` without a database |
| `lib/service/handlers.dart` | Changed | `CreateProductHandler` records `ProductCreated` |
| `lib/service/app.dart` | Changed | The key store and the feed in `ShopDeps`, and the keys and the effects in `buildShopApp` |
| `migrations/V3__cadence_idempotency.sql` | New | The table of the keys, a copy of the file of `cadence_sql` |
| `test/keys_and_effects_test.dart` | New | The tests of the keys and the effect |
| `test/create_product_test.dart` | Changed | The effects in `MkApp` |
| `test/update_product_test.dart` | Changed | The effects in `MkApp` |
| `test/staff_test.dart` | Changed | The effects in `MkApp` |
| `test/pg_product_store_test.dart` | Changed | The feed, and a test of the keys on Postgres |

## Idempotency keys

`CreateProduct` changes one line:

```dart
idempotency: Idempotency.optional(),
```

A request can now have the header `Idempotency-Key`, a text of 16 to 255 characters, for example a UUID. The
engine keeps the response of the first request with the key. A request again with the key and the same body gets
that response, and the handler does not run. The same key with a different body gets 422 with
`cadence.idempotency_key_reused`. `Idempotency.required()` makes the key necessary.

The keys need a store. On Postgres the store is `PgIdempotencyStore` in the transaction of the request, so the key
and the product commit together, or not at all. `ShopDeps.bound` gives it:

```dart
factory ShopDeps.bound(ShopDeps root, PgTx tx, Work<ShopDeps> work) => ShopDeps(
  products: PgProductStore(tx, work: work),
  keys: PgIdempotencyStore(tx, work: work),
  feed: root.feed,
  pool: root.pool,
);
```

`buildShopApp` gets `idempotency: (deps) => deps.keys`. The table of the keys is in the file
`lib/sql/postgres/cadence_idempotency.sql` of `cadence_sql`. The step copies it to `migrations` as the next version.
Without a database, `InMemoryKeyStore` keeps the keys in the memory of one process.

## Effects

A handler does not call other systems. It **records** an effect, and the engine delivers it at the right time. The
event is a class of your own:

<!-- sample: ../../examples/tutorial/step_07/lib/service/effects.dart#effects -->
```dart
/// A product was created.
final class ProductCreated {
  /// Makes the event for the product [productId] with the [name].
  const ProductCreated(this.productId, this.name);

  /// The id of the new product.
  final String productId;

  /// The name of the new product.
  final String name;
}

/// The effects of the app. After the commit, the feed of the catalog announces each new product.
///
/// `afterCommit` does not keep the effect. If the process stops after the commit, the message is lost. That costs
/// little for a message to the team. For an effect that must not be lost, use `EffectRoute.outbox`.
final shopEffects = EffectRegistry<ShopDeps>([
  EffectRoute.afterCommit<ProductCreated, ShopDeps>(
    handle: (event, ctx, deps) => deps.feed.announce('New product: ${event.name} (${event.productId})'),
  ),
]);
```

`CreateProductHandler` records the event before it replies:

```dart
ctx.effects.record(ProductCreated(product.id, product.name));
```

`afterCommit` delivers the effect after the transaction commits. If the request fails, for example with 409, the
transaction rolls back and the team gets no message. A request again with the same key does not run the handler,
so it does not record the event again.

An `afterCommit` effect is not kept, so a crash after the commit loses it. For an effect that must arrive, such as
an event for an other service, use `EffectRoute.outbox`: the engine writes the event in the transaction, and a relay
sends it. [Units of work, transactions and effects](../concepts/units-of-work.md) compares the two.

## Check it

`MkApp` gives a fake key store when an endpoint uses keys, and takes the effects of the app:

<!-- sample: ../../examples/tutorial/step_07/test/keys_and_effects_test.dart#test -->
```dart
void main() {
  late MemoryProductFeed feed;
  late MkApp<ShopDeps> app;

  setUp(() {
    feed = MemoryProductFeed();
    app = MkApp(
      routes: serviceRoutes,
      authenticator: const StaffAuthenticator(),
      effects: EffectHandling(registry: shopEffects),
      dependencies: ShopDeps.fake(feed: feed),
    );
  });

  MkRequest create(Map<String, Object?> data) => MkRequest.post('/products', data: data).bearer('local-editor');

  test('a request again with the same key gets the first response, and creates one product', () async {
    final data = {'name': 'Floor lamp', 'priceCents': 12900};
    final first = await app.send(create(data).idempotencyKey('9f8b6c2e-0a51-4d7e-b3c4-1e2f3a4b5c6d'));
    final again = await app.send(create(data).idempotencyKey('9f8b6c2e-0a51-4d7e-b3c4-1e2f3a4b5c6d'));
    expect((first.status, again.status), (201, 201));
    expect(again.data, first.data);
    expect(feed.messages, ['New product: Floor lamp (prd_1)']);
  });

  test('the same key with a different body gets 422', () async {
    await app.send(
      create({'name': 'Floor lamp', 'priceCents': 12900}).idempotencyKey('9f8b6c2e-0a51-4d7e-b3c4-1e2f3a4b5c6d'),
    );
    final res = await app.send(
      create({'name': 'Desk lamp', 'priceCents': 4500}).idempotencyKey('9f8b6c2e-0a51-4d7e-b3c4-1e2f3a4b5c6d'),
    );
    expect(res, allOf(hasProblem(status: 422), hasIssue(code: 'cadence.idempotency_key_reused')));
  });

  test('a request that fails sends no message', () async {
    await app.send(create({'name': 'Floor lamp', 'priceCents': 12900}));
    expect(await app.send(create({'name': 'Floor lamp', 'priceCents': 1})), hasProblem(status: 409));
    expect(feed.messages, hasLength(1));
  });
}
```

The test on Postgres uses the app of `buildShopApp`, with `PgIdempotencyStore` in each transaction. It calls
`handled.afterResponse` after each request, as a runtime does after it sends the response: the effects run there.

```sh
cadence check
dart test
```

Next: [Step 8: Pagination and a container](step-08.md).
