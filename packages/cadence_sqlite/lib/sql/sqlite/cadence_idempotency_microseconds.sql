-- Changes the times of `cadence_idempotency` from milliseconds to microseconds (cadence_sqlite 0.4.0).
-- Apply this file one time if the table came from the `cadence_idempotency.sql` of cadence_sqlite 0.3.0 or earlier.
-- Copy it into the migrations of your service, and give it the next version of your migration tool.
-- Do not apply it to a table from a later `cadence_idempotency.sql`. That table already keeps microseconds.
UPDATE cadence_idempotency SET expires_at = expires_at * 1000;
