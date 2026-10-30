-- A copy of lib/sql/postgres/cadence_outbox.sql of cadence_sql.
-- The table of `PgOutboxStore`: one row for each effect in the outbox.
-- Copy this file into the migrations of your service, and give it the next version of your migration tool.
-- The status of an entry is pending, claimed, delivered or dead.
CREATE TABLE cadence_outbox (
  effect_id text PRIMARY KEY,
  type text NOT NULL,
  data jsonb,
  eager boolean NOT NULL,
  request_id text NOT NULL,
  endpoint text NOT NULL,
  recorded_at timestamptz NOT NULL,
  ordering_key text,
  trace_id text,
  traceparent text,
  subject text,
  version text,
  status text NOT NULL DEFAULT 'pending',
  attempts integer NOT NULL DEFAULT 0,
  due_at timestamptz NOT NULL,
  lease_until timestamptz,
  issues jsonb
);

CREATE INDEX cadence_outbox_open ON cadence_outbox (recorded_at, effect_id)
  WHERE status IN ('pending', 'claimed');

CREATE INDEX cadence_outbox_ordering_key ON cadence_outbox (ordering_key, recorded_at, effect_id)
  WHERE status IN ('pending', 'claimed') AND ordering_key IS NOT NULL;
