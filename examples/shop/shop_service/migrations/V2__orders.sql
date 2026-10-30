-- The orders of the shop, their refunds, and the sequence of the refund ids.
CREATE SEQUENCE refund_ids;

CREATE TABLE orders (
  order_id text PRIMARY KEY,
  shop_id text NOT NULL,
  placed_by text NOT NULL,
  status text NOT NULL,
  paid_at timestamptz NOT NULL,
  currency text NOT NULL,
  version integer NOT NULL,
  refunded_minor bigint NOT NULL,
  chargeback boolean NOT NULL,
  lines jsonb NOT NULL
);

CREATE TABLE refunds (
  refund_id text PRIMARY KEY,
  order_id text NOT NULL REFERENCES orders,
  total_minor bigint NOT NULL,
  currency text NOT NULL,
  lines jsonb NOT NULL,
  reason text NOT NULL,
  note text,
  restock boolean NOT NULL,
  requested_by text NOT NULL,
  approval_reasons jsonb NOT NULL,
  created_at timestamptz NOT NULL
);
