-- The products of the dev database: the same as the products of the dev root in memory.
-- Apply this folder on a dev database only. Each statement does nothing if its row is there.
INSERT INTO products (product_id, name, price_cents)
VALUES ('prd_1', 'Desk lamp', 4500), ('prd_2', 'Floor lamp', 12900), ('prd_3', 'Desk chair', 15900)
ON CONFLICT DO NOTHING;

-- The sequence must not give an id of the seed again.
SELECT setval('product_ids', greatest((SELECT count(*) FROM products), 1));
