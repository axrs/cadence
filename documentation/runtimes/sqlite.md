# Running on SQLite

A service that keeps its data in one SQLite file, on one host: the unit of work, the stores of the idempotency
keys, the outbox and the jobs, and the paging and the filters of a list.

## When to use it

SQLite needs no database server: the database is a file next to the service. Use it for a service that runs as
one process on one host, for example a small API, an internal tool, or the dev loop of a service that uses Postgres
in production.

| Runtime | SQLite |
|---|---|
| [shelf](shelf.md), [relic](relic.md), [dart_frog](dart-frog.md) | Yes: one process |
| [`cadence_server`](server.md) | Yes, with one worker (`WORKERS=1`). The write queue is for each process, so two workers write at the same time and wait on the file lock |
| [A container](containers.md) | Yes, with the file on a volume and one replica |
| [AWS Lambda](lambda.md) | No. Each instance has its own disk. Use [DynamoDB](aws.md) |

Do not put the file on a disk that several hosts share, for example NFS. To copy the file to object storage as it
changes, use a tool such as [Litestream](https://litestream.io); cadence does not do it.

## Setup

[Add the package](../getting-started/installation.md#add-a-package-of-cadence) `cadence_sqlite`. It bundles SQLite, so
you install nothing else. It does not import `postgres`. `cadence create --db sqlite` makes a project that has it.

The dependencies of a request hold the transaction of its work:

<!-- sample: lib/runtimes/sqlite/shop_deps.dart#deps -->
```dart
/// The dependencies of a request: the transaction of its work, and the work.
final class ShopDeps {
  /// Makes the dependencies of the root, with no transaction.
  const ShopDeps(this.database) : tx = null, work = null;

  /// Makes the dependencies of a request in the transaction [tx].
  ShopDeps.bound(ShopDeps root, SqliteTx this.tx, Work<ShopDeps> this.work) : database = root.database;

  /// The SQLite database of the service.
  final SqliteDatabase database;

  /// The transaction of the request, or `null` for the root.
  final SqliteTx? tx;

  /// The work of the request, or `null` for the root.
  final Work<ShopDeps>? work;
}
```

The app gets a `SqliteUnitOfWork`, and a store of each kind on the transaction of the request:

<!-- sample: lib/runtimes/sqlite/shop_deps.dart#app -->
```dart
/// Builds the app on the SQLite [database]. Each request runs in one transaction.
///
/// The stores of the idempotency keys, the outbox and the jobs use the transaction of the request.
Checked<SimpleApp<ShopDeps>> buildShopApp(SqliteDatabase database, List<Route<Object?, ShopDeps>> routes) => App.build(
  routes: routes,
  root: ShopDeps(database),
  work: SqliteUnitOfWork<ShopDeps, ShopDeps>(database: (root) => root.database, bind: ShopDeps.bound),
  idempotency: IdempotencyKeys(store: (deps) => SqliteIdempotencyStore(deps.tx!, work: deps.work)),
  effects: EffectHandling(outbox: (deps) => SqliteOutboxStore(deps.tx!, work: deps.work), relay: null),
  jobs: Jobs(store: (deps) => SqliteJobStore(deps.tx!, work: deps.work)),
);
```

`SqliteDatabase.open` opens the file. The method does not change the tables:

<!-- sample: lib/runtimes/sqlite/shop_deps.dart#open -->
```dart
/// Opens the database file of the service at [path], and makes its app.
///
/// Apply the files of `lib/sql/sqlite` of `cadence_sqlite`, and the migrations of the service, before the start.
Future<Checked<SimpleApp<ShopDeps>>> openShop(String path, List<Route<Object?, ShopDeps>> routes) async =>
    switch (await SqliteDatabase.open(path)) {
      Fail(:final issues) => Fail(issues),
      Pass(value: final database) => buildShopApp(database, routes),
    };
```

Make the tables before the first request. Each store has its table in `lib/sql/sqlite` of `cadence_sqlite`. Copy
the files into the migrations of the service, and apply them with your migration tool, for example Flyway with the
URL `jdbc:sqlite:<path>`.

| Store | Table | File |
|---|---|---|
| `SqliteIdempotencyStore` | `cadence_idempotency` | `cadence_idempotency.sql` |
| `SqliteOutboxStore` | `cadence_outbox` | `cadence_outbox.sql` |
| `SqliteJobStore` | `cadence_jobs` | `cadence_jobs.sql` |
| `SqliteSessionStore` | `cadence_sessions` | `cadence_sessions.sql` |

Each store passes the conformance suite of its kind in `cadence_test`. A time in these tables is an integer, the
microseconds since 1970 in UTC, and Data is JSON text.

Version 0.3.0 and earlier of `cadence_sqlite` kept the times of `cadence_sessions` and `cadence_idempotency` in
milliseconds. If your service made one of these tables with such a version, copy the migration of the table into the
migrations of the service, as the next version, and apply it one time:

| Table | Migration |
|---|---|
| `cadence_sessions` | `cadence_sessions_microseconds.sql`, which also renames `idle_ms` to `idle_us` |
| `cadence_idempotency` | `cadence_idempotency_microseconds.sql` |

Without the migration, `SqliteSessionStore` gives a `Fail`, because the column `idle_us` is not there.
`SqliteIdempotencyStore` sees each old key as expired, so a retry of an old request runs again. Do not apply a
migration to a table that a later `cadence_sessions.sql` or `cadence_idempotency.sql` made.

`cadence create my_notes --db sqlite` writes a starter with this setup, its table in `migrations/`, and tests that
make a new SQLite file (see [the project layout](../getting-started/project-layout.md#a-database-with-flyway)).

## Browser sessions

SQLite has one write connection. A request that writes holds it until its work ends. The authenticator and the
handlers run inside that work, so a `SqliteSessionStore` with no transaction waits for the connection: a sign-in, a
sign-out, or the touch of a session after `touchInterval` gives `503` after `queueTimeout`. Give the sessions of each
request the transaction of the request. In a work that only reads, the store does not touch the session, so a read
never waits for the write connection:

<!-- sample: lib/runtimes/sqlite/portal_sessions.dart#sessions -->
```dart
/// The root of the portal: the database, and the sessions on the database.
typedef PortalRoot = ({SqliteDatabase database, Sessions sessions});

/// The dependencies of a request: the sessions in the transaction of the request, and the transaction.
typedef PortalDeps = ({Sessions sessions, SqliteTx? tx});

/// Builds the portal on the SQLite [database].
///
/// The sessions of each request, and the authenticator, use the transaction of the request. Thus a sign-in, a
/// sign-out and a touch do not wait for the write connection that the request holds.
Checked<App<PortalRoot, PortalDeps>> buildPortal(SqliteDatabase database, List<Route<Object?, PortalDeps>> routes) {
  final sessions = Sessions(store: SqliteSessionStore(database));
  return App.build(
    routes: routes,
    root: (database: database, sessions: sessions),
    authenticator: sessions.authenticator(storeOf: (deps) => deps.sessions.store),
    work: SqliteUnitOfWork(
      database: (root) => root.database,
      bind: (root, tx, work) => (sessions: root.sessions.withStore(SqliteSessionStore(root.database, tx: tx)), tx: tx),
      unbound: (root) => (sessions: root.sessions, tx: null),
    ),
  );
}
```

A request that only reads holds no write connection. There, the store writes the touch in a transaction of its own. If
a request rolls back, its writes of sessions roll back too: a sign-in leaves no session, and a touch is lost, which
does no harm.

## How a request runs

`SqliteDatabase.open` opens one write connection and two read connections, each on its own isolate. A statement
never blocks the isolate of the server.

| Request | Connection | Waits |
|---|---|---|
| `GET`, `HEAD`, `QUERY` (a read-only work) | A read connection, with no transaction | No |
| Each other method | The write connection, in `BEGIN IMMEDIATE`, until the commit or the rollback | For the write queue |

The writes go one after the other, in the sequence of their arrival. A request that writes takes its turn when its
work begins, before the handler, and holds the write connection until its work ends. A read sees the last commit,
also while a write is open. Each statement of a read sees its own last commit, so two statements of one `GET` can
see two different commits.

A write waits a maximum of the queue timeout, and not after the deadline of the request. Then the request leaves
the queue, and the response is `503` with `Retry-After`. The trace shows the wait as the time between the note
`work.options` and the step `work begin`.

## Paging and filters

`SqliteKeyset` gives the `ORDER BY`, the boundary after the cursor, and the page of a list endpoint.
`SqliteFilter` gives the `WHERE` condition of its filters. Both use `?` placeholders, the same as
`SqliteTx.execute`. They have the same rules as `PgKeyset` and `PgFilter` of `cadence_sql`; see
[Pagination](../guides/pagination.md).

<!-- sample: lib/runtimes/sqlite/shop_deps.dart#list -->
```dart
/// Reads one page of the products in the transaction [tx], with the [filters] and the paging of [request].
Future<Checked<Page<Product>>> listProducts(
  SqliteTx tx,
  PageRequest<ProductSort> request,
  Map<String, Filter<Object?>?> filters,
) async {
  final Checked<SqliteKeyset<Product, ProductSort>> keyset = SqliteKeyset.of(
    request,
    columns: {
      ProductSort.createdAt: SqliteSortColumn(
        'created_at',
        (product) => product.createdAt,
        // The column keeps a time as microseconds. The cursor keeps it as an ISO 8601 text.
        param: (key) => DateTime.parse(key?.toString() ?? '').microsecondsSinceEpoch,
      ),
      ProductSort.name: SqliteSortColumn('name', (product) => product.name),
    },
    tieBreaker: SqliteSortColumn('product_id', (product) => product.id),
  );
  final where = SqliteFilter.of(filters, columns: const {'name': SqliteFilterColumn('name')});
  switch ((keyset, where)) {
    case (Pass(value: final page), Pass(value: final filter)):
      final rows = await tx.execute(
        'SELECT product_id, name, created_at FROM products WHERE ${filter.sql} AND ${page.boundary} '
        'ORDER BY ${page.orderBy} LIMIT ${page.fetch}',
        parameters: [...filter.params, ...page.params],
      );
      return rows.map((result) => page.page([for (final row in result.rows) _productOf(row)]));
    case (Fail(:final issues), _) || (_, Fail(:final issues)):
      return Fail(issues);
  }
}
```

| Operator | On SQLite |
|---|---|
| `prefix` | `substr(a, 1, length(?)) = ?`. It keeps the case of the letters, because `LIKE` of SQLite does not. An index does not make it faster |
| `eq`, `ne`, `in` on `SqliteFilterColumn.json` | The column keeps a JSON array as text, and the condition looks in `json_each`. It takes the place of an array of Postgres |
| A flag, a time | The default parameter is `1` or `0`, and the microseconds since 1970 in UTC |

## Options

| Option | Default | What it does |
|---|---|---|
| `SqliteDatabase.open(readers:)` | `2` | The number of read connections |
| `SqliteDatabase.open(busyTimeout:)` | 5 seconds | How long a statement waits for a lock of the file |
| `SqliteUnitOfWork(queueTimeout:)` | 5 seconds | How long a write waits for the write connection |
| `SqliteUnitOfWork(retry:)` | `RetryPolicy.none()` | One process has no concurrent update, so the engine does not run a request again |

`open` sets the WAL journal, `synchronous = NORMAL` and foreign keys. A read connection is read-only
(`query_only`). An in-memory database is a `Fail`, because it cannot have more than one connection.

## Issues and statuses

| Issue kind | Status | When |
|---|---|---|
| `Unavailable` | `503`, with `Retry-After: 1` | A write waited longer than the queue timeout or the deadline |
| `Unexpected`, with a `SqliteError` | `500` | A statement failed. The error has the result codes of SQLite, for example `2067` for `SQLITE_CONSTRAINT_UNIQUE` |

## Tests

A test opens a new file in a temporary folder, makes the tables, and closes the database at the end. It needs no
server and no container. The tests of `cadence create --db sqlite` do this with the files of `migrations` and
`dev_data`. For the handlers, use the stores in memory and the [test kit](../testing/README.md).

## Limits

- One process for each file. A second process writes outside the write queue, and waits on the lock of the file
  for `busyTimeout`.
- SQLite has no statement timeout. The timeout of a work limits only the wait in the queue.
- A request that can write holds the write connection for its whole handler. Keep the handlers short, and do slow
  calls in a [job](../guides/jobs.md) or as an effect (see [units of work](../concepts/units-of-work.md)).
- No replication. Back the file up, or copy it with a tool such as Litestream.
