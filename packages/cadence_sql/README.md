# cadence_sql

SQL units of work for cadence: one Postgres transaction for each request, with `package:postgres`.

Status: **pre-release**.

```dart
final pool = PgPool.endpoint(Endpoint(host: 'localhost', database: 'shop', username: 'shop', password: secret));

final shopWork = SqlUnitOfWork<ShopRoot, ShopDeps, PgTx>(
  begin: (root, options) => root.pool.begin(options),
  bind: (root, tx, work) => ShopDeps.bound(root, tx, work),
  commit: (tx) => tx.commit(),
  rollback: (tx) => tx.rollback(),
);
```

The tests start Postgres in a container with `docker` (or `podman`). Without a container runtime, they skip.
