-- The table of the log of `PgWebhookStore`: one row for each attempt to deliver an outgoing webhook.
-- Copy this file into the migrations of your service, and give it the next version of your migration tool.
CREATE TABLE cadence_webhook_attempts (
  subscription_id text NOT NULL,
  message_id text NOT NULL,
  event_type text NOT NULL,
  attempt integer NOT NULL,
  started_at timestamptz NOT NULL,
  outcome text NOT NULL,
  status integer,
  error text,
  duration_ms integer NOT NULL
);

CREATE INDEX cadence_webhook_attempts_subscription ON cadence_webhook_attempts (subscription_id, started_at DESC);

CREATE INDEX cadence_webhook_attempts_started ON cadence_webhook_attempts (started_at);
