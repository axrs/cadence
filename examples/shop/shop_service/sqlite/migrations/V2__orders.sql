-- The orders of the shop on SQLite, their refunds, and the counter of the refund ids.
-- The times are microseconds since 1970-01-01 in UTC. The lines and the reasons are JSON text. A flag is 0 or 1.
CREATE TABLE refund_ids (n INTEGER PRIMARY KEY AUTOINCREMENT);

CREATE TABLE orders (
  order_id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL,
  placed_by TEXT NOT NULL,
  status TEXT NOT NULL,
  paid_at INTEGER NOT NULL,
  currency TEXT NOT NULL,
  version INTEGER NOT NULL,
  refunded_minor INTEGER NOT NULL,
  chargeback INTEGER NOT NULL,
  lines TEXT NOT NULL
);

CREATE TABLE refunds (
  refund_id TEXT PRIMARY KEY,
  order_id TEXT NOT NULL REFERENCES orders,
  total_minor INTEGER NOT NULL,
  currency TEXT NOT NULL,
  lines TEXT NOT NULL,
  reason TEXT NOT NULL,
  note TEXT,
  restock INTEGER NOT NULL,
  requested_by TEXT NOT NULL,
  approval_reasons TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
