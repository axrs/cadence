-- The table of `PgOperationStore`: one row for each long-running operation.
-- Copy this file into the migrations of your service, and give it the next version of your migration tool.
CREATE TABLE cadence_operations (
  id text PRIMARY KEY,
  name text NOT NULL,
  state text NOT NULL,
  subject text,
  tenant text,
  issuer text,
  created_at timestamptz NOT NULL,
  updated_at timestamptz NOT NULL,
  progress double precision,
  message text,
  location text,
  problem jsonb
);

CREATE INDEX cadence_operations_finished ON cadence_operations (updated_at)
  WHERE state IN ('succeeded', 'failed', 'cancelled');
