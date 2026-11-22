-- The table of `PgSessionStore`: one row for each browser session.
-- Copy this file into the migrations of your service, and give it the next version of your migration tool.
-- The key is the SHA-256 hash of the id of the session. The table never has the id.
CREATE TABLE cadence_sessions (
  hash text PRIMARY KEY,
  subject text NOT NULL,
  data jsonb NOT NULL,
  created_at timestamptz NOT NULL,
  touched_at timestamptz NOT NULL,
  idle_ms bigint NOT NULL,
  expires_at timestamptz NOT NULL,
  idle_expires_at timestamptz NOT NULL
);

CREATE INDEX cadence_sessions_idle_expires_at ON cadence_sessions (idle_expires_at);
