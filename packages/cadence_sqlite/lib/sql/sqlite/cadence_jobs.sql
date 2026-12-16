-- The table of `SqliteJobStore`: one row for each job.
-- Copy this file into the migrations of your service, and give it the next version of your migration tool.
-- The state is a name of `JobState`: queued, claimed, done, cancelled or dead. The due_at is the due time of the
-- enqueue. The ready_at is the time from which a worker can claim the job. The times are microseconds since
-- 1970-01-01 in UTC. The input and the issues are JSON text.
CREATE TABLE cadence_jobs (
  job_id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  input TEXT,
  queue TEXT NOT NULL,
  dedupe_key TEXT,
  request_id TEXT,
  trace_id TEXT,
  traceparent TEXT,
  scheduled_for INTEGER,
  enqueued_at INTEGER NOT NULL,
  due_at INTEGER NOT NULL,
  ready_at INTEGER NOT NULL,
  state TEXT NOT NULL DEFAULT 'queued',
  attempts INTEGER NOT NULL DEFAULT 0,
  lease_until INTEGER,
  issues TEXT,
  note TEXT
);

CREATE UNIQUE INDEX cadence_jobs_slot ON cadence_jobs (name, scheduled_for)
  WHERE scheduled_for IS NOT NULL;

CREATE INDEX cadence_jobs_open ON cadence_jobs (queue, ready_at, job_id)
  WHERE state IN ('queued', 'claimed');

-- Only one queued or claimed job can have a name and a dedupe key. A claim and a retry keep the key (D154).
-- To change the index of an older table, run `DROP INDEX cadence_jobs_dedupe;` and then the statement below. If two
-- live jobs have the same name and key, the statement fails. Then set the key of one of them to NULL.
CREATE UNIQUE INDEX cadence_jobs_dedupe ON cadence_jobs (name, dedupe_key)
  WHERE state IN ('queued', 'claimed') AND dedupe_key IS NOT NULL;
