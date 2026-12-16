# Changelog

## 1.0.0

- fix: SqliteJobStore makes a dedupe key unique among the queued and claimed jobs, with a unique index
- fix: skip the touch of a session in a work that only reads
- fix: write SQLite sessions inside the transaction of the request, with SqliteSessionStore(database, tx: tx)

## 0.5.0

- feature: wrap the hash of a session in a value type
- feature: wrap the id of a request in a value type
- feature: wrap the id of an effect in a value type
- feature: wrap the id of a job in a value type

## 0.4.0

- feature: put the data last in the arguments of sql, sqlite, auth, webhooks, uploads and treble
- feature: name the optional arguments of the issue kinds
- feature: name the dependencies of the app deps in core
- feature: give the stores the same names
- feature: share the suites of the keysets, the filters and the codecs
- feature: share the keyset page of the SQL stores
- feature: name the conflict reasons of the stores once
- feature: share the stored Data and the replay of a response
- fix: store the times of SQLite in one unit
- fix: give the same answer for bad data and bad cursors in each store

## 0.3.0

- fix: give each reason one form, and follow the STE check
- feature: share the codec of a stored issue
- feature: keep sessions in Postgres, SQLite and DynamoDB
- feature: name the test doubles with one rule

## 0.2.1

- fix: drop a row with a NULL JSON array for ne in the SQLite filter
- fix: complete each close call of a SQLite connection
- fix: cancel a skipped slot only while no worker claimed it
- fix: need Dart 3.11 in each package and starter
- fix: keep a cancel of an operation, and write the progress of a job without a wait
- fix: change a job or an outbox entry only with the attempt of its claim
- fix: skip each slot while an older run is open

## 0.2.0

- feature: filter lists in SQLite
- feature: page lists in SQLite
- feature: keep jobs in SQLite
- feature: keep outbox entries in SQLite
- feature: keep idempotency keys in SQLite
- feature: run each request in a transaction through one write queue

## 0.1.0

- feature: open a SQLite database with one writer and readers
