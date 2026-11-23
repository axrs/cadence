-- The table of `SqliteSessionStore`: one row for each browser session.
-- Copy this file into the migrations of your service, and give it the next version of your migration tool.
-- The key is the SHA-256 hash of the id of the session. The table never has the id.
-- The times are microseconds since 1970-01-01 in UTC. The idle time is in microseconds. The data is JSON text.
CREATE TABLE cadence_sessions (
  hash TEXT PRIMARY KEY,
  subject TEXT NOT NULL,
  data TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  touched_at INTEGER NOT NULL,
  idle_us INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  idle_expires_at INTEGER NOT NULL
);

CREATE INDEX cadence_sessions_idle_expires_at ON cadence_sessions (idle_expires_at);
