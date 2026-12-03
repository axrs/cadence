-- Changes the times of `cadence_sessions` from milliseconds to microseconds (cadence_sqlite 0.4.0).
-- Apply this file one time if the table came from the `cadence_sessions.sql` of cadence_sqlite 0.3.0 or earlier.
-- Copy it into the migrations of your service, and give it the next version of your migration tool.
-- Do not apply it to a table from a later `cadence_sessions.sql`. That table already keeps microseconds.
UPDATE cadence_sessions
SET created_at = created_at * 1000,
    touched_at = touched_at * 1000,
    idle_ms = idle_ms * 1000,
    expires_at = expires_at * 1000,
    idle_expires_at = idle_expires_at * 1000;

ALTER TABLE cadence_sessions RENAME COLUMN idle_ms TO idle_us;
