-- The products and the orders of the dev database: the same as `seedProducts` and `seedOrders` of `localRoot`.
-- `compose.yaml` gives this folder to Flyway; a production database does not get it. Flyway applies a file that
-- starts with R__ again each time that the file changes, so each statement does nothing if its row is there.
INSERT INTO products (product_id, sku, name, description, price_minor, cost_minor, currency, supplier_id, status,
  version, created_at, updated_at, images)
VALUES
  ('prd_1', 'LAMP-01', 'Desk lamp', 'A small lamp for a desk.', 1995, 997, 'EUR',
    '4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c', 'published', 1, '2026-12-01T00:00:00Z', '2026-12-01T00:00:00Z', '[]'),
  ('prd_2', 'CHAIR-01', 'Oak chair', NULL, 12900, 6450, 'EUR',
    '4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c', 'published', 1, '2026-12-01T00:00:00Z', '2026-12-01T00:00:00Z', '[]'),
  ('prd_draft', 'SOFA-01', 'Sofa', NULL, 89900, 44950, 'EUR',
    '4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c', 'draft', 1, '2026-12-01T00:00:00Z', '2026-12-01T00:00:00Z', '[]'),
  ('prd_old', 'STOOL-01', 'Stool', NULL, 4500, 2250, 'EUR',
    '4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c', 'discontinued', 1, '2026-12-01T00:00:00Z', '2026-12-01T00:00:00Z', '[]')
ON CONFLICT DO NOTHING;

-- The sequence of the ids continues after the largest id prd_<n>.
SELECT setval('product_ids', coalesce(max(substring(product_id FROM '^prd_([0-9]+)$')::bigint), 0) + 1, false)
FROM products;

INSERT INTO orders (order_id, shop_id, placed_by, status, paid_at, currency, version, refunded_minor, chargeback,
  lines)
SELECT id, shop, placed_by, 'delivered', '2026-12-01T00:00:00Z', 'AUD', 1, 0, false,
  '[{"line_id": "lin_1", "quantity": 3, "unit_minor": 5000, "refunded_quantity": 0},
    {"line_id": "lin_2", "quantity": 1, "unit_minor": 2000, "refunded_quantity": 0}]'
FROM (VALUES ('ord_1', 'shp_1', 'usr_buyer'), ('ord_2', 'shp_1', 'usr_customer'), ('ord_3', 'shp_2', 'usr_buyer'))
  AS seed (id, shop, placed_by)
ON CONFLICT DO NOTHING;
