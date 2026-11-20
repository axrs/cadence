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

-- Only one queued job can have a name and a dedupe key. A claim clears the dedupe key, so a retry of the job that goes
-- back to the queue does not conflict with a new job.
CREATE UNIQUE INDEX cadence_jobs_dedupe ON cadence_jobs (name, dedupe_key)
  WHERE state = 'queued' AND dedupe_key IS NOT NULL;
