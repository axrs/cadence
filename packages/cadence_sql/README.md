# cadence_sql

SQL units of work and stores for cadence: one Postgres transaction for each request, with `package:postgres`.
This package is part of cadence 0.1, a pre-release.

## What it does

- **`SqlUnitOfWork`.** Begins one transaction for each request, and commits or rolls it back after the reply. A
  handler never commits. The transaction takes a connection only when the handler runs a statement.
- **`PgPool` and `PgTx`.** The pool of connections and one transaction. A statement gives a `Checked` result and
  does not throw. A concurrent update gives a `Conflict` that the unit of work can retry.
- **Stores in the transaction.** `PgIdempotencyStore`, `PgOutboxStore`, `PgJobStore` and `PgOperationStore` write
  in the transaction of the request, so the data of a request, its effects and its operations commit together.
- **Outgoing webhooks.** `PgWebhookStore` keeps the subscriptions and the log of the attempts of `cadence_webhooks`,
  outside the transaction of a request.
- **Browser sessions.** `PgSessionStore` keeps the sessions of `Sessions` in `cadence_auth`, outside the transaction
  of a request. It keeps only the hash of the id of each session.
- **Wake the relay.** `PgOutboxStore` sends `NOTIFY cadence_outbox` when an entry commits. Give the signals of
  `PgOutboxWake` to `RelayOptions(wake:)`, and the relay claims the entry at once, not at its next poll.
- **The tables of the stores.** `lib/sql/postgres` has one SQL file for each store. Copy the files into the
  migrations of your service, and apply them with your migration tool, for example Flyway. cadence does not change
  the schema of your database.
- **Lists.** `Keyset` and `SqlFilter` give the SQL of keyset paging and of the filters of a list endpoint.
- **Tests.** `package:cadence_sql/testing.dart` starts a Postgres database in a container with `docker` or
  `podman`.

## Install

The package is not on pub.dev yet. Until it is, use a path dependency to a checkout of the cadence repository
(see [Installation](../../documentation/getting-started/installation.md)):

```yaml
dependencies:
  cadence_sql:
    path: ../cadence/packages/cadence_sql
```

When the package is on pub.dev, use `dart pub add cadence_sql`.

## Example

The root has the pool. The dependencies of one request have stores in the transaction of that request:

<!-- sample: ../../examples/tutorial/step_04/lib/service/app.dart#deps -->
```dart
/// The dependencies that the route factories get. They are also the root of the app.
///
/// A root with a [pool] uses Postgres. The unit of work begins a transaction for each request, and [ShopDeps.bound]
/// gives the stores of that transaction. A root with no [pool] has its stores in memory.
final class ShopDeps {
  /// Makes the dependencies.
  const ShopDeps({required this.products, this.pool});

  /// Makes the dependencies of a test. Each store that you do not give is an empty store in memory.
  factory ShopDeps.fake({ProductStore? products}) => ShopDeps(products: products ?? InMemoryProductStore());

  /// Makes the root on the Postgres [pool].
  factory ShopDeps.postgres(PgPool pool) => ShopDeps(products: PgProductStore.unbound(pool), pool: pool);

  /// Makes the dependencies of one request, in the transaction [tx] of the request.
  factory ShopDeps.bound(ShopDeps root, PgTx tx, Work<ShopDeps> work) => ShopDeps(
    products: PgProductStore(tx, work: work),
    pool: root.pool,
  );

  /// The store of the products.
  final ProductStore products;

  /// The pool of Postgres connections, or `null` if the stores are in memory.
  final PgPool? pool;
}
```

[example/example.dart](example/example.dart) has a full app on Postgres, and runs with
`dart run example/example.dart`. Give the database in `DATABASE_URL`.

## Its place in the packages

- It depends on `cadence`, `cadence_contract` and `postgres`.
- An app gives an `SqlUnitOfWork` to `App.build`, and the stores to `App.build` in `IdempotencyKeys`, `EffectHandling` and `Jobs`.
- The tests start Postgres in a container. Without a container runtime, they skip.

`dart run tool/check_imports.dart` checks the rules of the packages. See
[Packages](../../documentation/reference/packages.md).

## Documentation

- [Units of work, transactions and effects](../../documentation/concepts/units-of-work.md)
- [Tutorial step 4](../../documentation/tutorial/step-04.md): a Postgres store
- [Pagination, filters and sorts](../../documentation/guides/pagination.md) and [Idempotency keys](../../documentation/guides/idempotency.md)
