-- Retail360: one list of what happened to every raw row, in every file.
-- This is the backbone of reconciliation: raw rows = accepted + duplicate + rejected + excluded.

\set ON_ERROR_STOP on

CREATE OR REPLACE VIEW staging.row_outcomes AS
SELECT 'stores.csv' AS source_file, ingest_row_id, outcome, reason_code FROM staging.stores_checked
UNION ALL SELECT 'products.csv',          ingest_row_id, outcome, reason_code FROM staging.products_checked
UNION ALL SELECT 'web_customers.csv',     ingest_row_id, outcome, reason_code FROM staging.web_customers_checked
UNION ALL SELECT 'pos_customers.csv',     ingest_row_id, outcome, reason_code FROM staging.pos_customers_checked
UNION ALL SELECT 'web_orders.csv',        ingest_row_id, outcome, reason_code FROM staging.web_orders_checked
UNION ALL SELECT 'web_order_items.csv',   ingest_row_id, outcome, reason_code FROM staging.web_order_items_checked
UNION ALL SELECT 'pos_receipts.csv',      ingest_row_id, outcome, reason_code FROM staging.pos_receipts_checked
UNION ALL SELECT 'pos_receipt_items.csv', ingest_row_id, outcome, reason_code FROM staging.pos_receipt_items_checked
UNION ALL SELECT 'returns.csv',           ingest_row_id, outcome, reason_code FROM staging.returns_checked;

-- Everything that didn't make it into the warehouse, with the reason (the data-quality report)
CREATE OR REPLACE VIEW staging.rejected_records AS
SELECT * FROM staging.row_outcomes WHERE outcome <> 'ACCEPTED';

-- Summary: one row per file and outcome
CREATE OR REPLACE VIEW staging.quality_summary AS
SELECT source_file, outcome, coalesce(reason_code, '-') AS reason_code, count(*) AS rows
FROM staging.row_outcomes
GROUP BY source_file, outcome, reason_code
ORDER BY source_file, outcome, reason_code;
