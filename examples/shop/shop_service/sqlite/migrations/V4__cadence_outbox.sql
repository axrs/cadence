-- A copy of lib/sql/sqlite/cadence_outbox.sql of cadence_sqlite.
-- The table of `SqliteOutboxStore`: one row for each effect in the outbox.
-- Copy this file into the migrations of your service, and give it the next version of your migration tool.
-- The status of an entry is pending, claimed, delivered or dead. The times are microseconds since 1970-01-01 in
-- UTC. The data and the issues are JSON text. `eager` is 0 or 1.
CREATE TABLE cadence_outbox (
  effect_id TEXT PRIMARY KEY,
  type TEXT NOT NULL,
  data TEXT,
  eager INTEGER NOT NULL,
  request_id TEXT NOT NULL,
  endpoint TEXT NOT NULL,
  recorded_at INTEGER NOT NULL,
  ordering_key TEXT,
  trace_id TEXT,
  traceparent TEXT,
  subject TEXT,
  version TEXT,
  status TEXT NOT NULL DEFAULT 'pending',
  attempts INTEGER NOT NULL DEFAULT 0,
  due_at INTEGER NOT NULL,
  lease_until INTEGER,
  issues TEXT
);

CREATE INDEX cadence_outbox_open ON cadence_outbox (recorded_at, effect_id)
  WHERE status IN ('pending', 'claimed');

CREATE INDEX cadence_outbox_ordering_key ON cadence_outbox (ordering_key, recorded_at, effect_id)
  WHERE status IN ('pending', 'claimed') AND ordering_key IS NOT NULL;
