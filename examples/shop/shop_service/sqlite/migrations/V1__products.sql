-- The products of the shop on SQLite, and the counter of their ids.
-- Flyway applies each file of this folder once, in the sequence of its version. Do not change a file after a
-- database got it: add a file with the next version.
-- The times are microseconds since 1970-01-01 in UTC. The images are JSON text.
-- SQLite has no sequence: each new id adds a row to product_ids, and AUTOINCREMENT gives the next number.
CREATE TABLE product_ids (n INTEGER PRIMARY KEY AUTOINCREMENT);

CREATE TABLE products (
  product_id TEXT PRIMARY KEY,
  sku TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  description TEXT,
  price_minor INTEGER NOT NULL,
  cost_minor INTEGER NOT NULL,
  currency TEXT NOT NULL,
  supplier_id TEXT NOT NULL,
  status TEXT NOT NULL,
  version INTEGER NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  images TEXT NOT NULL DEFAULT '[]'
);
