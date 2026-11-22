/// SQLite units of work and stores for cadence: one transaction for each request, with one write queue.
///
/// - [SqliteDatabase] opens a database file with one write connection and read connections.
/// - [SqliteConnection] runs one connection on its own isolate, so a statement does not block the server.
/// - [SqliteUnitOfWork] begins one [SqliteTx] for each request. The writes wait in one [SqliteWriteQueue].
/// - [SqliteIdempotencyStore] keeps the idempotency keys in the transaction of the request.
/// - [SqliteOutboxStore] keeps the outbox: the effects of a request, until a relay delivers them.
/// - [SqliteJobStore] keeps the queue of the jobs.
/// - [SqliteSessionStore] keeps the browser sessions of `Sessions` in `cadence_auth`.
/// - [SqliteKeyset] gives the SQL of keyset paging for a list endpoint.
/// - [SqliteFilter] gives the SQL condition of the filters of a list endpoint.
///
/// The package is for one process. Do not use it on AWS Lambda.
library;

// The library imports itself, so that the references in the comment above can name the exported types.
import 'cadence_sqlite.dart';

export 'src/sqlite_connection.dart';
export 'src/sqlite_database.dart';
export 'src/sqlite_filter.dart';
export 'src/sqlite_idempotency_store.dart';
export 'src/sqlite_job_store.dart';
export 'src/sqlite_keyset.dart';
export 'src/sqlite_outbox_store.dart';
export 'src/sqlite_session_store.dart';
export 'src/sqlite_tx.dart';
export 'src/sqlite_unit_of_work.dart';
export 'src/sqlite_write_queue.dart';
