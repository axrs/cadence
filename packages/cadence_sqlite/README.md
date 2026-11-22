# cadence_sqlite

SQLite units of work and stores for cadence: one transaction for each request, with one write queue. This package
is part of cadence 0.1, a pre-release.

## What it does

- **`SqliteDatabase`.** Opens one database file with the WAL journal, one write connection and some read
  connections. A read does not wait for a write.
- **`SqliteConnection`.** Runs one connection on its own isolate, so a statement does not block the server. A
  statement gives a `Checked` result and does not throw.
- **`SqliteUnitOfWork`.** Begins one `SqliteTx` for each request. A request with a safe method (`GET`, `HEAD` or
  `QUERY`) reads on the read connections and does not wait. Any other request waits in one write queue, runs
  `BEGIN IMMEDIATE`, and commits or rolls back after the reply. The wait counts in the time of the request: if it is
  too long, the response is `503` with `Retry-After`.
- **`SqliteIdempotencyStore`.** Keeps the idempotency keys in the table `cadence_idempotency`, in the transaction of
  the request. Make the table with [`lib/sql/sqlite/cadence_idempotency.sql`](lib/sql/sqlite/cadence_idempotency.sql).
- **`SqliteOutboxStore`.** Keeps the outbox in the table `cadence_outbox`: the request appends its effects in its
  transaction, and a relay claims them with a lease. Make the table with
  [`lib/sql/sqlite/cadence_outbox.sql`](lib/sql/sqlite/cadence_outbox.sql).
- **`SqliteJobStore`.** Keeps the queue of the jobs in the table `cadence_jobs`: a request enqueues a job in its
  transaction, and a worker claims it with a lease. A slot of a scheduled job runs one time. Make the table with
  [`lib/sql/sqlite/cadence_jobs.sql`](lib/sql/sqlite/cadence_jobs.sql).
- **`SqliteSessionStore`.** Keeps the browser sessions of `Sessions` in `cadence_auth` in the table
  `cadence_sessions`, outside the transaction of a request. Make the table with
  [`lib/sql/sqlite/cadence_sessions.sql`](lib/sql/sqlite/cadence_sessions.sql).
- **`SqliteKeyset`.** Gives the `ORDER BY`, the boundary and the page of keyset paging for a list endpoint, with
  `?` placeholders.
- **`SqliteFilter`.** Gives the `WHERE` condition of the filters of a list endpoint. A JSON array column takes the
  place of an SQL array.

The package uses [`sqlite3`](https://pub.dev/packages/sqlite3), which bundles SQLite. You do not install SQLite.
The package is for one process. Do not use it on AWS Lambda, or on a disk that several hosts share.

## Install

The package is not on pub.dev yet. Until it is, use a path dependency to a checkout of the cadence repository
(see [Installation](../../documentation/getting-started/installation.md)):

```yaml
dependencies:
  cadence_sqlite:
    path: ../cadence/packages/cadence_sqlite
```

## Example

[example/example.dart](example/example.dart) opens a database, writes a note in a transaction and reads it.
