-- The products and the orders of the dev database on SQLite: the same as `seedProducts` and `seedOrders` of
-- `localRoot`. A production database does not get this folder. Each statement does nothing if its row is there.
-- The times are microseconds since 1970-01-01 in UTC: 1796083200000000 is 2026-12-01T00:00:00Z.
INSERT OR IGNORE INTO products (product_id, sku, name, description, price_minor, cost_minor, currency, supplier_id,
  status, version, created_at, updated_at, images)
VALUES
  ('prd_1', 'LAMP-01', 'Desk lamp', 'A small lamp for a desk.', 1995, 997, 'EUR',
    '4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c', 'published', 1, 1796083200000000, 1796083200000000, '[]'),
  ('prd_2', 'CHAIR-01', 'Oak chair', NULL, 12900, 6450, 'EUR',
    '4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c', 'published', 1, 1796083200000000, 1796083200000000, '[]'),
  ('prd_draft', 'SOFA-01', 'Sofa', NULL, 89900, 44950, 'EUR',
    '4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c', 'draft', 1, 1796083200000000, 1796083200000000, '[]'),
  ('prd_old', 'STOOL-01', 'Stool', NULL, 4500, 2250, 'EUR',
    '4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c', 'discontinued', 1, 1796083200000000, 1796083200000000, '[]');

-- The counter of the ids continues after the largest id prd_<n>.
INSERT OR IGNORE INTO product_ids (n)
SELECT m FROM (SELECT max(CAST(substr(product_id, 5) AS INTEGER)) AS m FROM products WHERE product_id GLOB 'prd_[0-9]*')
WHERE m IS NOT NULL;

INSERT OR IGNORE INTO orders (order_id, shop_id, placed_by, status, paid_at, currency, version, refunded_minor,
  chargeback, lines)
SELECT column1, column2, column3, 'delivered', 1796083200000000, 'AUD', 1, 0, 0,
  '[{"line_id": "lin_1", "quantity": 3, "unit_minor": 5000, "refunded_quantity": 0},
    {"line_id": "lin_2", "quantity": 1, "unit_minor": 2000, "refunded_quantity": 0}]'
FROM (VALUES ('ord_1', 'shp_1', 'usr_buyer'), ('ord_2', 'shp_1', 'usr_customer'), ('ord_3', 'shp_2', 'usr_buyer'));
