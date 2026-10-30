-- #docregion table
-- The table of the products, and the sequence of their ids.
-- The unique index on the lower-case name makes the name unique. Two requests at the same time cannot both get the
-- name.
CREATE SEQUENCE product_ids;

CREATE TABLE products (
  product_id text PRIMARY KEY,
  name text NOT NULL,
  price_cents integer NOT NULL
);

CREATE UNIQUE INDEX products_name ON products (lower(name));
-- #enddocregion table
