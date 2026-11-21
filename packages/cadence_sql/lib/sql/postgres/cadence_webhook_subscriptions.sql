-- The table of the subscriptions of `PgWebhookStore`: one row for each endpoint that gets outgoing webhooks.
-- Copy this file into the migrations of your service, and give it the next version of your migration tool.
-- The secrets are signing secrets. Give access to this table only to the service.
CREATE TABLE cadence_webhook_subscriptions (
  id text PRIMARY KEY,
  url text NOT NULL,
  secrets text[] NOT NULL,
  event_types text[] NOT NULL,
  state text NOT NULL,
  failing_since timestamptz,
  disabled_at timestamptz,
  disabled_reason text
);

CREATE INDEX cadence_webhook_subscriptions_types ON cadence_webhook_subscriptions USING gin (event_types)
  WHERE state = 'enabled';
