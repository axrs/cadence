# Changelog

## 1.0.0

- fix: PgIdempotencyStore.claim claims again if the row of a live key is gone, and does not throw
- fix: PgJobStore keeps the dedupe key of a claimed job, so a key is unique among the queued and claimed jobs
- fix: write Postgres webhook records inside the request's transaction
- fix: write Postgres sessions inside the request's transaction

## 0.7.0

- feature: wrap the hash of a session in a value type
- feature: wrap the id of a request in a value type
- feature: wrap the id of an effect in a value type
- feature: wrap the ids of webhooks and SQS messages in value types
- feature: wrap the id of a job in a value type

## 0.6.0

- feature: put the data last in the arguments of sql, sqlite, auth, webhooks, uploads and treble
- feature: name the optional arguments of the issue kinds
- feature: name the dependencies of the app deps in core
- feature: give the stores the same names
- feature: share the suites of the keysets, the filters and the codecs
- feature: share the keyset page of the SQL stores
- feature: name the conflict reasons of the stores once
- feature: share the stored Data and the replay of a response
- feature: move the test helpers out of the runtime of the extensions
- fix: give the same answer for bad data and bad cursors in each store

## 0.5.0

- fix: give each reason one form, and follow the STE check
- feature: name the values of a URI and the job results the same way
- feature: share the codec of a stored issue
- feature: keep sessions in Postgres, SQLite and DynamoDB
- feature: name the test doubles with one rule
- feature: wake the relay with LISTEN and NOTIFY
- feature: keep the webhooks in Postgres

## 0.4.1

- fix: add one queued job for each dedupeKey in Postgres
- fix: compare the issuer of the caller for an operation
- fix: keep a row with a NULL item for the array ne filter on Postgres
- fix: cancel a skipped slot only while no worker claimed it
- fix: cast the array of an in filter to the element type
- fix: need Dart 3.11 in each package and starter
- fix: keep a cancel of an operation, and write the progress of a job without a wait
- fix: change a job or an outbox entry only with the attempt of its claim
- fix: skip each slot while an older run is open

## 0.4.0

- feature: give the settings of an app in groups
- feature: remove the call of a field
- feature: make issues from a list that can be empty
- fix: show no null in the texts of the other packages

## 0.3.0

- feature: keep operations in Postgres
- feature: remove the containers of cadence dev and the schema lists of the stores
- feature: ship the tables of the stores as SQL files

## 0.2.0

- feature: link relay and job spans to the request

## 0.1.0

- feature: add SqlFilter
- feature: add Keyset paging
- feature: add Postgres job store
- feature: add idempotency retention cleanup
- feature: add Postgres product store and devRoot
- feature: add Postgres outbox store
- feature: add Postgres idempotency store
- feature: answer 503 when no connection is free in time
- feature: map Postgres serialization failures to retries
- feature: add SqlUnitOfWork
