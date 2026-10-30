-- The products of the shop, and the sequence of their ids.
-- Flyway applies each file of this folder once, in the sequence of its version. Do not change a file after a
-- database got it: add a file with the next version.
CREATE SEQUENCE product_ids;

CREATE TABLE products (
  product_id text PRIMARY KEY,
  sku text NOT NULL UNIQUE,
  name text NOT NULL,
  description text,
  price_minor bigint NOT NULL,
  cost_minor bigint NOT NULL,
  currency text NOT NULL,
  supplier_id text NOT NULL,
  status text NOT NULL,
  version integer NOT NULL,
  created_at timestamptz NOT NULL,
  updated_at timestamptz NOT NULL,
  images jsonb NOT NULL DEFAULT '[]'
);
