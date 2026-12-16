-- The table of `PgJobStore`: one row for each job.
-- Copy this file into the migrations of your service, and give it the next version of your migration tool.
-- The state is a name of `JobState`: queued, claimed, done, cancelled or dead. The due_at is the due time of the
-- enqueue. The ready_at is the time from which a worker can claim the job.
CREATE TABLE cadence_jobs (
  job_id text PRIMARY KEY,
  name text NOT NULL,
  input jsonb,
  queue text NOT NULL,
  dedupe_key text,
  request_id text,
  trace_id text,
  traceparent text,
  scheduled_for timestamptz,
  enqueued_at timestamptz NOT NULL,
  due_at timestamptz NOT NULL,
  ready_at timestamptz NOT NULL,
  state text NOT NULL DEFAULT 'queued',
  attempts integer NOT NULL DEFAULT 0,
  lease_until timestamptz,
  issues jsonb,
  note text
);

CREATE UNIQUE INDEX cadence_jobs_slot ON cadence_jobs (name, scheduled_for)
  WHERE scheduled_for IS NOT NULL;

CREATE INDEX cadence_jobs_open ON cadence_jobs (queue, ready_at, job_id)
  WHERE state IN ('queued', 'claimed');

-- Only one queued or claimed job can have a name and a dedupe key. A claim and a retry keep the key (D154).
-- To change the index of an older table, run `DROP INDEX cadence_jobs_dedupe;` and then the statement below. An older
-- claim cleared the key of its job, so the rows of the older table do not conflict.
CREATE UNIQUE INDEX cadence_jobs_dedupe ON cadence_jobs (name, dedupe_key)
  WHERE state IN ('queued', 'claimed') AND dedupe_key IS NOT NULL;
