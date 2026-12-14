-- Retail360: queries for the live demo, in the order you'll show them.
-- Run each one on its own in pgAdmin (highlight it, F5).

-- ------------------------------------------------------------------ 1. Every raw row is accounted for
SELECT source_file,
       count(*)                                     AS raw_rows,
       count(*) FILTER (WHERE outcome = 'ACCEPTED')  AS accepted,
       count(*) FILTER (WHERE outcome = 'DUPLICATE') AS duplicate,
       count(*) FILTER (WHERE outcome = 'REJECTED')  AS rejected,
       count(*) FILTER (WHERE outcome = 'EXCLUDED')  AS excluded
FROM staging.row_outcomes
GROUP BY source_file
ORDER BY source_file;

-- ------------------------------------------------------------------ 2. One defect, raw -> decision
-- A web order whose timestamp has no time zone: we can't know the real instant, so it's rejected.
SELECT r.ingest_row_id, r.web_order_id, r.placed_at AS raw_text, c.outcome, c.reason_code
FROM raw.web_orders r
JOIN staging.web_orders_checked c USING (ingest_row_id)
WHERE c.reason_code = 'MISSING_TZ'
LIMIT 3;

-- ------------------------------------------------------------------ 3. The DST cases
SELECT store_code, terminal_id, receipt_number, sold_at_raw, utc_offset, store_zone,
       sold_at_utc, sale_local_date, outcome, reason_code
FROM staging.pos_receipts_checked
WHERE sold_at_raw LIKE '2025-11-02 01:%' OR reason_code IN ('NONEXISTENT_LOCAL_TIME', 'TZ_OFFSET_CONFLICT')
ORDER BY sold_at_raw;

-- ------------------------------------------------------------------ 4. Local business date vs UTC date
-- Evening sales in Vancouver/Calgary land on the next day in UTC; we report the local day.
SELECT st.store_code, f.sold_at_utc,
       (f.sold_at_utc AT TIME ZONE 'UTC')::date AS utc_date,
       f.sale_local_date                        AS business_date
FROM analytics.fact_sales f
JOIN analytics.dim_store st USING (store_key)
WHERE (f.sold_at_utc AT TIME ZONE 'UTC')::date <> f.sale_local_date
LIMIT 5;

SELECT count(*) AS sale_lines_on_a_different_day_in_utc
FROM analytics.fact_sales
WHERE (sold_at_utc AT TIME ZONE 'UTC')::date <> sale_local_date;

-- ------------------------------------------------------------------ 5. One person, two systems
-- 5a. Merged: a web record and a store record with no loyalty ID but the same email
SELECT canonical_customer_id, source_system, source_customer_id, loyalty_id, email_norm, match_rule
FROM staging.customer_identity_map
WHERE canonical_customer_id = (SELECT min(canonical_customer_id) FROM staging.customer_identity_map
                               WHERE match_rule = 'EMAIL_EXACT');

-- 5b. NOT merged: same email, two different loyalty IDs -> kept apart and flagged for review
SELECT email_norm, canonical_customer_id, source_system, source_customer_id, loyalty_id
FROM staging.customer_identity_map
WHERE email_conflict_flag
ORDER BY email_norm, source_system
LIMIT 4;

-- ------------------------------------------------------------------ 6. Fan-out: the classic double count
-- WRONG: joining two facts on order_id repeats sale lines once per return.
SELECT sum(s.net_sales_amount) AS inflated_sales
FROM analytics.fact_sales s
JOIN analytics.fact_returns r ON r.original_order_id = s.order_id;
-- RIGHT: aggregate returns to the sale line first, then join.
SELECT sum(s.net_sales_amount) AS sales_of_returned_orders
FROM analytics.fact_sales s
WHERE s.order_id IN (SELECT original_order_id FROM analytics.fact_returns);

-- ------------------------------------------------------------------ 7. Trace a report number to raw rows
-- Example: Vancouver merchandise sales in December 2025, then the raw lines behind it.
SELECT sum(f.net_sales_amount) AS vancouver_dec_2025
FROM analytics.fact_sales f
JOIN analytics.dim_store st USING (store_key)
JOIN analytics.dim_date d   USING (date_key)
WHERE st.store_code = 'VAN01' AND d.year_month = '2025-12';

SELECT f.sales_line_id, f.net_sales_amount, f.raw_line_file, f.raw_line_row_id,
       r.store_code, r.terminal_id, r.receipt_number, r.quantity, r.unit_price, r.line_discount
FROM analytics.fact_sales f
JOIN analytics.dim_store st USING (store_key)
JOIN analytics.dim_date d   USING (date_key)
JOIN raw.pos_receipt_items r ON r.ingest_row_id = f.raw_line_row_id
WHERE st.store_code = 'VAN01' AND d.year_month = '2025-12'
LIMIT 5;

-- ------------------------------------------------------------------ 8. Test results
SELECT test_group, status, count(*) FROM audit.test_results GROUP BY 1, 2 ORDER BY 1;
