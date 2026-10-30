-- A copy of lib/sql/postgres/cadence_idempotency.sql of cadence_sql.
-- The table of `PgIdempotencyStore`: one row for each idempotency key.
-- Copy this file into the migrations of your service, and give it the next version of your migration tool.
CREATE TABLE cadence_idempotency (
  subject text NOT NULL,
  endpoint text NOT NULL,
  key text NOT NULL,
  fingerprint text NOT NULL,
  expires_at timestamptz NOT NULL,
  status integer,
  headers jsonb,
  data jsonb,
  contract text,
  PRIMARY KEY (subject, endpoint, key)
);

CREATE INDEX cadence_idempotency_expires_at ON cadence_idempotency (expires_at);
