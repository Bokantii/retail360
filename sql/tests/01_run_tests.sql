-- Retail360: automated tests. The pipeline stops if any test fails.
-- Expected values come from the generator's answer key (data/raw/_expected_outcomes.json)
-- and manifest (data/raw/_manifest.json), read straight into psql variables.

\set ON_ERROR_STOP on
\set manifest `cat data/raw/_manifest.json`
\set expected `cat data/raw/_expected_outcomes.json`

DROP TABLE IF EXISTS audit.test_results;
CREATE TABLE audit.test_results (
    test_group  text,
    test_name   text PRIMARY KEY,
    observed    numeric,
    expected    numeric,
    status      text GENERATED ALWAYS AS (CASE WHEN observed = expected THEN 'PASS' ELSE 'FAIL' END) STORED,
    run_at      timestamptz DEFAULT now()
);

-- helpers: expected counts and manifest row counts as tables
CREATE TEMP TABLE exp AS SELECT key, value::numeric AS value FROM jsonb_each_text((:'expected'::jsonb) -> 'expected_counts');
CREATE TEMP TABLE man AS SELECT key AS file, (value ->> 'rows')::numeric AS rows FROM jsonb_each((:'manifest'::jsonb) -> 'files');
CREATE TEMP VIEW o AS SELECT source_file, outcome, reason_code FROM staging.row_outcomes;

-- ================================================================ 1. raw load = manifest
INSERT INTO audit.test_results (test_group, test_name, observed, expected)
SELECT 'raw load', 'raw rows = manifest: ' || m.file, r.n, m.rows
FROM man m
JOIN (SELECT 'stores.csv' f, count(*) n FROM raw.stores
      UNION ALL SELECT 'products.csv', count(*) FROM raw.products
      UNION ALL SELECT 'web_customers.csv', count(*) FROM raw.web_customers
      UNION ALL SELECT 'web_orders.csv', count(*) FROM raw.web_orders
      UNION ALL SELECT 'web_order_items.csv', count(*) FROM raw.web_order_items
      UNION ALL SELECT 'pos_customers.csv', count(*) FROM raw.pos_customers
      UNION ALL SELECT 'pos_receipts.csv', count(*) FROM raw.pos_receipts
      UNION ALL SELECT 'pos_receipt_items.csv', count(*) FROM raw.pos_receipt_items
      UNION ALL SELECT 'returns.csv', count(*) FROM raw.returns) r ON r.f = m.file;

-- ================================================================ 2. every raw row has exactly one outcome
INSERT INTO audit.test_results (test_group, test_name, observed, expected)
SELECT 'reconciliation', 'every raw row has one outcome (rows missing or doubled)',
       (SELECT sum(abs(m.rows - coalesce(x.n, 0))) FROM man m
        LEFT JOIN (SELECT source_file, count(*) n FROM o GROUP BY 1) x ON x.source_file = m.file), 0
UNION ALL
SELECT 'reconciliation', 'no raw row appears twice in row_outcomes',
       (SELECT count(*) FROM (SELECT source_file, ingest_row_id FROM staging.row_outcomes
                              GROUP BY 1, 2 HAVING count(*) > 1) d), 0;

-- ================================================================ 3. outcomes = answer key
INSERT INTO audit.test_results (test_group, test_name, observed, expected)
SELECT 'cleaning', t.name, t.observed, e.value
FROM (VALUES
    ('web_customers_duplicates',     (SELECT count(*) FROM o WHERE source_file = 'web_customers.csv' AND outcome = 'DUPLICATE')),
    ('canonical_customers',          (SELECT count(DISTINCT canonical_customer_id) FROM staging.customer_identity_map)),
    ('web_orders_accepted',          (SELECT count(*) FROM o WHERE source_file = 'web_orders.csv' AND outcome = 'ACCEPTED')),
    ('web_orders_excluded_status',   (SELECT count(*) FROM o WHERE source_file = 'web_orders.csv' AND outcome = 'EXCLUDED')),
    ('web_orders_rejected',          (SELECT count(*) FROM o WHERE source_file = 'web_orders.csv' AND reason_code = 'MISSING_TZ')),
    ('web_lines_duplicate',          (SELECT count(*) FROM o WHERE source_file = 'web_order_items.csv' AND outcome = 'DUPLICATE')),
    ('web_lines_orphan',             (SELECT count(*) FROM o WHERE source_file = 'web_order_items.csv' AND reason_code = 'ORPHAN_LINE')),
    ('web_lines_unknown_sku',        (SELECT count(*) FROM o WHERE source_file = 'web_order_items.csv' AND reason_code = 'UNKNOWN_SKU')),
    ('web_lines_invalid_quantity',   (SELECT count(*) FROM o WHERE source_file = 'web_order_items.csv' AND reason_code = 'INVALID_QUANTITY')),
    ('web_lines_invalid_discount',   (SELECT count(*) FROM o WHERE source_file = 'web_order_items.csv' AND reason_code = 'INVALID_DISCOUNT')),
    ('web_lines_parent_rejected',    (SELECT count(*) FROM o WHERE source_file = 'web_order_items.csv' AND reason_code = 'PARENT_REJECTED')),
    ('web_lines_parent_excluded',    (SELECT count(*) FROM o WHERE source_file = 'web_order_items.csv' AND reason_code = 'PARENT_EXCLUDED')),
    ('pos_receipts_accepted',        (SELECT count(*) FROM o WHERE source_file = 'pos_receipts.csv' AND outcome = 'ACCEPTED')),
    ('pos_receipts_excluded_status', (SELECT count(*) FROM o WHERE source_file = 'pos_receipts.csv' AND outcome = 'EXCLUDED')),
    ('pos_receipts_unknown_store',   (SELECT count(*) FROM o WHERE source_file = 'pos_receipts.csv' AND reason_code = 'UNKNOWN_STORE')),
    ('pos_receipts_nonexistent_time',(SELECT count(*) FROM o WHERE source_file = 'pos_receipts.csv' AND reason_code = 'NONEXISTENT_LOCAL_TIME')),
    ('pos_receipts_ambiguous_time',  (SELECT count(*) FROM o WHERE source_file = 'pos_receipts.csv' AND reason_code = 'AMBIGUOUS_LOCAL_TIME')),
    ('pos_receipts_offset_conflict', (SELECT count(*) FROM o WHERE source_file = 'pos_receipts.csv' AND reason_code = 'TZ_OFFSET_CONFLICT')),
    ('pos_lines_duplicate',          (SELECT count(*) FROM o WHERE source_file = 'pos_receipt_items.csv' AND outcome = 'DUPLICATE')),
    ('pos_lines_invalid_discount',   (SELECT count(*) FROM o WHERE source_file = 'pos_receipt_items.csv' AND reason_code = 'INVALID_DISCOUNT')),
    ('pos_lines_parent_rejected',    (SELECT count(*) FROM o WHERE source_file = 'pos_receipt_items.csv' AND reason_code = 'PARENT_REJECTED')),
    ('pos_lines_parent_excluded',    (SELECT count(*) FROM o WHERE source_file = 'pos_receipt_items.csv' AND reason_code = 'PARENT_EXCLUDED')),
    ('returns_accepted',             (SELECT count(*) FROM o WHERE source_file = 'returns.csv' AND outcome = 'ACCEPTED')),
    ('returns_excluded_status',      (SELECT count(*) FROM o WHERE source_file = 'returns.csv' AND outcome = 'EXCLUDED')),
    ('returns_orphan',               (SELECT count(*) FROM o WHERE source_file = 'returns.csv' AND reason_code = 'ORPHAN_RETURN')),
    ('returns_over_return',          (SELECT count(*) FROM o WHERE source_file = 'returns.csv' AND reason_code = 'OVER_RETURN')),
    ('returns_refund_too_high',      (SELECT count(*) FROM o WHERE source_file = 'returns.csv' AND reason_code = 'INVALID_REFUND')),
    ('returns_before_sale',          (SELECT count(*) FROM o WHERE source_file = 'returns.csv' AND reason_code = 'RETURN_BEFORE_SALE'))
) AS t(name, observed)
JOIN exp e ON e.key = t.name;

-- the specific rows the answer key says must be rejected for timezone reasons
INSERT INTO audit.test_results (test_group, test_name, observed, expected)
SELECT 'timezone', 'DST overlap receipts with an offset are accepted',
       (SELECT count(*) FROM staging.pos_receipts_checked
        WHERE store_code || '|' || terminal_id || '|' || receipt_number IN
              (SELECT jsonb_array_elements_text((:'expected'::jsonb) -> 'defects' -> 'P5_ambiguous_resolved_by_offset'))
          AND outcome = 'ACCEPTED'), 2
UNION ALL
SELECT 'identity', 'email conflicts flagged, not merged',
       (SELECT count(*) FROM staging.customer_identity_map WHERE email_conflict_flag),
       2 * ((:'expected'::jsonb) -> 'identity' ->> 'email_conflicts_not_merged')::numeric;

-- ================================================================ 4. timezone unit tests (fixed cases)
INSERT INTO audit.test_results (test_group, test_name, observed, expected)
VALUES
 ('timezone', 'same instant, different offsets are equal',
   ('2025-12-01T20:00:00-05:00'::timestamptz = '2025-12-02T01:00:00Z'::timestamptz)::int, 1),
 ('timezone', 'Vancouver 21:30 sale: UTC date is the next day',
   ((((SELECT instant FROM staging.resolve_local_time('2025-12-14 21:30:00', 'America/Vancouver', NULL)) AT TIME ZONE 'UTC')::date
     = '2025-12-15'::date)::int), 1),
 ('timezone', 'Vancouver 21:30 sale: business date stays Dec 14',
   ((((SELECT instant FROM staging.resolve_local_time('2025-12-14 21:30:00', 'America/Vancouver', NULL)) AT TIME ZONE 'America/Vancouver')::date
     = '2025-12-14'::date)::int), 1),
 ('timezone', 'spring-forward gap 02:30 is rejected',
   ((SELECT reason_code FROM staging.resolve_local_time('2025-03-09 02:30:00', 'America/Toronto', NULL)) = 'NONEXISTENT_LOCAL_TIME')::int, 1),
 ('timezone', 'fall-back overlap 01:30 without offset is rejected',
   ((SELECT reason_code FROM staging.resolve_local_time('2025-11-02 01:30:00', 'America/Toronto', NULL)) = 'AMBIGUOUS_LOCAL_TIME')::int, 1),
 ('timezone', 'fall-back overlap 01:20 with -04:00 resolves to 05:20 UTC',
   ((SELECT instant FROM staging.resolve_local_time('2025-11-02 01:20:00', 'America/Toronto', '-04:00')) = '2025-11-02T05:20:00Z'::timestamptz)::int, 1),
 ('timezone', 'fall-back overlap 01:20 with -05:00 resolves to 06:20 UTC',
   ((SELECT instant FROM staging.resolve_local_time('2025-11-02 01:20:00', 'America/Toronto', '-05:00')) = '2025-11-02T06:20:00Z'::timestamptz)::int, 1),
 ('timezone', 'offset that disagrees with the zone is rejected',
   ((SELECT reason_code FROM staging.resolve_local_time('2025-07-01 12:00:00', 'America/Vancouver', '-05:00')) = 'TZ_OFFSET_CONFLICT')::int, 1),
 ('timezone', 'Calgary summer time is UTC-6',
   ((SELECT instant FROM staging.resolve_local_time('2025-07-01 12:00:00', 'America/Edmonton', NULL)) = '2025-07-01T18:00:00Z'::timestamptz)::int, 1);

-- ================================================================ 5. star schema integrity
INSERT INTO audit.test_results (test_group, test_name, observed, expected)
VALUES
 ('warehouse', 'fact_sales rows = accepted sale lines',
   (SELECT count(*) FROM analytics.fact_sales),
   (SELECT count(*) FROM o WHERE source_file IN ('web_order_items.csv', 'pos_receipt_items.csv') AND outcome = 'ACCEPTED')),
 ('warehouse', 'fact_returns rows = accepted returns',
   (SELECT count(*) FROM analytics.fact_returns),
   (SELECT count(*) FROM o WHERE source_file = 'returns.csv' AND outcome = 'ACCEPTED')),
 ('warehouse', 'no fan-out: fact net sales = staging net sales (cents)',
   (SELECT sum(net_sales_amount) FROM analytics.fact_sales),
   (SELECT sum(net_amount) FROM staging.web_order_items_checked WHERE outcome = 'ACCEPTED')
   + (SELECT sum(net_amount) FROM staging.pos_receipt_items_checked WHERE outcome = 'ACCEPTED')),
 ('warehouse', 'no fan-out: fact refunds = staging refunds (cents)',
   (SELECT sum(refund_amount) FROM analytics.fact_returns),
   (SELECT sum(refund_amount) FROM staging.returns_checked WHERE outcome = 'ACCEPTED')),
 ('warehouse', 'returned units never exceed sold units per line',
   (SELECT count(*) FROM (SELECT r.original_sales_line_key FROM analytics.fact_returns r
                          JOIN analytics.fact_sales s ON s.sales_line_key = r.original_sales_line_key
                          GROUP BY r.original_sales_line_key, s.units HAVING sum(r.returned_units) > s.units) x), 0),
 ('warehouse', 'refunds never exceed line value',
   (SELECT count(*) FROM (SELECT r.original_sales_line_key FROM analytics.fact_returns r
                          JOIN analytics.fact_sales s ON s.sales_line_key = r.original_sales_line_key
                          GROUP BY r.original_sales_line_key, s.net_sales_amount
                          HAVING sum(r.refund_amount) > s.net_sales_amount) x), 0),
 ('warehouse', 'every sale date exists in dim_date',
   (SELECT count(*) FROM analytics.fact_sales f LEFT JOIN analytics.dim_date d USING (date_key) WHERE d.date_key IS NULL), 0),
 ('warehouse', 'dim_date has no gaps',
   (SELECT count(*) FROM analytics.dim_date), (SELECT max(calendar_date) - min(calendar_date) + 1 FROM analytics.dim_date)),
 ('warehouse', 'guest sales sit on the Unknown customer (-1)',
   (SELECT count(*) FROM analytics.fact_sales f JOIN staging.int_sales_unified u USING (sales_line_id)
    WHERE (u.canonical_customer_id IS NULL) <> (f.customer_key = -1)), 0),
 ('analysis', '90-day repeat flags match the SQL insight query (eligible buyers)',
   (SELECT count(*) FROM analytics.dim_customer WHERE eligible_90d),
   (SELECT count(*) FROM (SELECT customer_key, min(sale_local_date) AS first_day FROM analytics.fact_sales
                          WHERE customer_key <> -1 GROUP BY 1) f
    WHERE f.first_day + 90 <= (SELECT max(sale_local_date) FROM analytics.fact_sales))),
 ('governance', 'no names or emails in the reporting customer table',
   (SELECT count(*) FROM information_schema.columns WHERE table_schema = 'analytics'
      AND column_name IN ('first_name', 'last_name', 'email', 'email_norm')), 0);

-- ================================================================ 6. format and character-length checks
-- Every accepted identifier has the expected shape and length (char_length counts characters).
INSERT INTO audit.test_results (test_group, test_name, observed, expected)
VALUES
 ('format & length', 'every SKU is 9 characters (SKU-00001)',
   (SELECT count(*) FROM staging.stg_products WHERE char_length(sku) <> 9 OR sku !~ '^SKU-\d{5}$'), 0),
 ('format & length', 'every loyalty ID is 8 characters (L + 7 digits)',
   (SELECT count(*) FROM staging.customer_identity_map
    WHERE loyalty_id IS NOT NULL AND (char_length(loyalty_id) <> 8 OR loyalty_id !~ '^L\d{7}$')), 0),
 ('format & length', 'every physical store code is 5 characters (TOR01)',
   (SELECT count(*) FROM analytics.dim_store WHERE NOT is_online AND char_length(store_code) <> 5), 0),
 ('format & length', 'every province code is 2 characters',
   (SELECT count(*) FROM staging.customer_identity_map WHERE char_length(province) <> 2), 0),
 ('format & length', 'every cleaned email has one @ and no spaces',
   (SELECT count(*) FROM staging.customer_identity_map
    WHERE email_norm !~ '^[^@\s]+@[^@\s]+\.[a-z]+$'), 0),
 ('format & length', 'every web order ID is 9 characters (WO0001234)',
   (SELECT count(*) FROM staging.web_orders_checked WHERE outcome = 'ACCEPTED' AND char_length(web_order_id) <> 9), 0);

-- ================================================================ report and stop on failure
SELECT test_group, status, count(*) AS tests FROM audit.test_results GROUP BY 1, 2 ORDER BY 1, 2;
SELECT test_name, observed, expected FROM audit.test_results WHERE status = 'FAIL';

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM audit.test_results WHERE status = 'FAIL') THEN
        RAISE EXCEPTION 'Retail360 tests failed: see audit.test_results';
    END IF;
END $$;
