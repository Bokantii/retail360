-- Retail360: one table of accepted sale lines from both systems (grain: one row per order line).
-- global_order_id makes order IDs unique across systems:
--   web   WEB-WO0001234
--   store POS-TOR01-T2-000123
-- Business date: web uses America/Toronto (company convention); stores use their own zone.

\set ON_ERROR_STOP on

DROP TABLE IF EXISTS staging.int_sales_unified CASCADE;

CREATE TABLE staging.int_sales_unified AS
SELECT 'WEB'                                   AS source_system,
       'WEB-' || o.web_order_id                AS global_order_id,
       i.line_number,
       'WEB-' || o.web_order_id || '#' || i.line_number AS sales_line_id,
       m.canonical_customer_id,                -- NULL = guest
       i.sku,
       'ONLINE'                                AS store_code,
       'ONLINE'                                AS channel_code,
       o.placed_at_utc                         AS sold_at_utc,
       o.sale_local_date,
       o.reporting_zone,
       i.quantity                              AS units,
       i.unit_price,
       i.gross_amount,
       i.line_discount                         AS discount_amount,
       i.net_amount                            AS net_sales_amount,
       i.unit_cost,
       i.ingest_row_id                         AS raw_line_row_id,
       'web_order_items.csv'                   AS raw_line_file
FROM staging.web_order_items_checked i
JOIN staging.web_orders_checked o
  ON o.web_order_id = i.web_order_id AND o.outcome = 'ACCEPTED'
LEFT JOIN staging.customer_identity_map m
  ON m.source_system = 'WEB' AND m.source_customer_id = o.web_customer_id
WHERE i.outcome = 'ACCEPTED'

UNION ALL

SELECT 'POS',
       'POS-' || r.store_code || '-' || r.terminal_id || '-' || r.receipt_number,
       i.line_number,
       'POS-' || r.store_code || '-' || r.terminal_id || '-' || r.receipt_number || '#' || i.line_number,
       m.canonical_customer_id,
       i.sku,
       r.store_code,
       'IN_STORE',
       r.sold_at_utc,
       r.sale_local_date,
       r.store_zone,
       i.quantity,
       i.unit_price,
       i.gross_amount,
       i.line_discount,
       i.net_amount,
       i.unit_cost,
       i.ingest_row_id,
       'pos_receipt_items.csv'
FROM staging.pos_receipt_items_checked i
JOIN staging.pos_receipts_checked r
  ON r.store_code = i.store_code AND r.terminal_id = i.terminal_id
 AND r.receipt_number = i.receipt_number AND r.outcome = 'ACCEPTED'
LEFT JOIN staging.customer_identity_map m
  ON m.source_system = 'POS' AND m.source_customer_id = r.pos_customer_id
WHERE i.outcome = 'ACCEPTED';

ALTER TABLE staging.int_sales_unified ADD PRIMARY KEY (sales_line_id);
