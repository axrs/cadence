-- A copy of lib/sql/sqlite/cadence_idempotency.sql of cadence_sqlite.
-- The table of `SqliteIdempotencyStore`: one row for each idempotency key.
-- Copy this file into the migrations of your service, and give it the next version of your migration tool.
-- The times are milliseconds since 1970-01-01 in UTC. The headers and the data are JSON text.
CREATE TABLE cadence_idempotency (
  subject TEXT NOT NULL,
  endpoint TEXT NOT NULL,
  key TEXT NOT NULL,
  fingerprint TEXT NOT NULL,
  expires_at INTEGER NOT NULL,
  status INTEGER,
  headers TEXT,
  data TEXT,
  contract TEXT,
  PRIMARY KEY (subject, endpoint, key)
);

CREATE INDEX cadence_idempotency_expires_at ON cadence_idempotency (expires_at);
