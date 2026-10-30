-- #docregion version
-- The version of each product, for the ETags of step 5.
ALTER TABLE products ADD COLUMN version integer NOT NULL DEFAULT 1;
-- #enddocregion version
