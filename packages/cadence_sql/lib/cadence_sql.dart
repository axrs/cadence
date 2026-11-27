/// SQL units of work and stores for cadence, on Postgres with `package:postgres`.
///
/// Each request runs in one transaction. The stores of the conventions write in the same transaction, so the data
/// of a request and its effects commit together, or not at all.
///
/// ## Transactions
///
/// - [PgUnitOfWork]: begins one transaction for each request, and commits or rolls it back after the reply.
/// - [PgPool] and [PgTx]: the pool of connections, and one transaction. A statement gives a `Checked` result.
/// - [PgErrors]: the error codes of Postgres that give a `Conflict` that a retry can fix.
///
/// ## Stores in the transaction
///
/// - [PgIdempotencyStore]: the idempotency keys and the responses that the engine keeps.
/// - [PgOutboxStore]: the outbox of the effects.
/// - [PgJobStore]: the queue of the background jobs.
///
/// ## Stores on the pool
///
/// - [PgSessionStore]: the browser sessions of `Sessions` in `cadence_auth`.
///
/// ## Lists
///
/// - [PgKeyset] and [PgSortColumn]: the order, the boundary and the page of keyset paging.
/// - [PgFilter] and [PgFilterColumn]: the condition of the filters of a list endpoint.
///
/// The library `testing.dart` starts a Postgres database in a container for the tests.
library;

// The library imports itself, so that the references in the comment above can name the exported types.
import 'cadence_sql.dart';

// `StoredIssue` is now in `cadence`. This library exports it again, so an import of it from here still operates.
export 'package:cadence/cadence.dart' show StoredIssue;
export 'src/pg_filter.dart';
export 'src/pg_idempotency_store.dart';
export 'src/pg_job_store.dart';
export 'src/pg_keyset.dart';
export 'src/pg_operation_store.dart';
export 'src/pg_outbox_store.dart';
export 'src/pg_outbox_wake.dart';
export 'src/pg_pool.dart' show PgErrors, PgPool, PgTx;
export 'src/pg_session_store.dart';
export 'src/pg_unit_of_work.dart';
export 'src/pg_webhook_store.dart';
