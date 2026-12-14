-- Retail360: returns (grain: one row per return line / return event).
-- A sale line can be returned in several events (e.g. 1 unit now, 1 unit later).
-- Checks: the original sale line must exist and be accepted; the return can't happen before the
-- sale; one event can't refund more than the line was worth; and, adding events up in time order,
-- the units returned can never exceed the units sold (window function running total).
-- Online returns carry an offset; in-store returns are store wall time -> same timezone policy.

\set ON_ERROR_STOP on

DROP TABLE IF EXISTS staging.returns_checked CASCADE;

CREATE TABLE staging.returns_checked AS
WITH base AS (
    SELECT r.ingest_row_id,
           trim(r.return_id)                                                             AS return_id,
           CASE WHEN trim(r.return_line) ~ '^\d+$' THEN trim(r.return_line)::int END     AS return_line,
           upper(trim(r.return_source))                                                  AS return_source,
           CASE WHEN upper(trim(r.return_source)) = 'WEB'
                THEN 'WEB-' || trim(r.original_order_id)
                ELSE 'POS-' || upper(trim(r.original_store_code)) || '-' || trim(r.original_terminal_id)
                     || '-' || trim(r.original_receipt_number) END                       AS original_global_order_id,
           CASE WHEN trim(r.original_line_number) ~ '^\d+$'
                THEN trim(r.original_line_number)::int END                               AS original_line_number,
           upper(trim(r.processing_store_code))                                          AS processing_store_code,
           r.processed_at                                                                AS processed_at_raw,
           lower(trim(r.status))                                                         AS status,
           CASE WHEN trim(r.quantity) ~ '^-?\d+$' THEN trim(r.quantity)::int END         AS returned_units,
           CASE WHEN trim(r.refund_amount) ~ '^-?\d+(\.\d{1,2})?$'
                THEN trim(r.refund_amount)::numeric(12,2) END                            AS refund_amount,
           s.iana_zone                                                                   AS processing_zone,
           row_number() OVER (PARTITION BY trim(r.return_id), trim(r.return_line) ORDER BY r.ingest_row_id) AS rn
    FROM raw.returns r
    LEFT JOIN staging.stg_stores s ON s.store_code = upper(trim(r.processing_store_code))
),
timed AS (
    SELECT b.*,
           coalesce(
               CASE WHEN processed_at_raw ~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(Z|[+-]\d{2}:\d{2})$'
                    THEN processed_at_raw::timestamptz END,
               tz.instant)                                                               AS returned_at_utc,
           CASE WHEN processed_at_raw ~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(Z|[+-]\d{2}:\d{2})$'
                THEN NULL ELSE tz.reason_code END                                        AS tz_reason
    FROM base b
    LEFT JOIN LATERAL staging.resolve_local_time(
        CASE WHEN b.processed_at_raw ~ '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$' THEN b.processed_at_raw::timestamp END,
        b.processing_zone, NULL) tz ON true
),
joined AS (
    SELECT t.*,
           u.sales_line_id, u.sold_at_utc, u.units AS sold_units, u.net_sales_amount AS line_net_amount,
           u.canonical_customer_id, u.sku, u.store_code AS original_store_code, u.channel_code AS original_channel_code,
           u.sale_local_date AS original_sale_local_date
    FROM timed t
    LEFT JOIN staging.int_sales_unified u
           ON u.global_order_id = t.original_global_order_id AND u.line_number = t.original_line_number
),
first_pass AS (
    SELECT j.*,
           CASE
               WHEN rn > 1                                         THEN 'DUPLICATE_KEY'
               WHEN processing_zone IS NULL                        THEN 'UNKNOWN_PROCESSING_STORE'
               WHEN returned_at_utc IS NULL                        THEN coalesce(tz_reason, 'UNPARSEABLE_TIMESTAMP')
               WHEN status = 'cancelled'                           THEN 'EXCLUDED_STATUS'
               WHEN status <> 'completed'                          THEN 'UNKNOWN_STATUS'
               WHEN sales_line_id IS NULL                          THEN 'ORPHAN_RETURN'
               WHEN returned_units IS NULL OR returned_units <= 0  THEN 'INVALID_QUANTITY'
               WHEN returned_at_utc < sold_at_utc                  THEN 'RETURN_BEFORE_SALE'
               WHEN refund_amount IS NULL OR refund_amount < 0
                    OR refund_amount > line_net_amount             THEN 'INVALID_REFUND'
           END AS first_reason
    FROM joined j
),
running AS (      -- running totals only over events that passed every other check
    SELECT ingest_row_id,
           sum(returned_units) OVER w AS cumulative_units,
           sum(refund_amount)  OVER w AS cumulative_refund
    FROM first_pass
    WHERE first_reason IS NULL
    WINDOW w AS (PARTITION BY sales_line_id ORDER BY returned_at_utc, return_id, return_line
                 ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
)
SELECT f.*,
       r.cumulative_units,
       r.cumulative_refund,
       coalesce(f.first_reason,
                CASE WHEN r.cumulative_units  > f.sold_units      THEN 'OVER_RETURN'
                     WHEN r.cumulative_refund > f.line_net_amount THEN 'REFUND_EXCEEDS_LINE' END) AS reason_code,
       CASE WHEN f.rn > 1 THEN 'DUPLICATE'
            WHEN f.first_reason = 'EXCLUDED_STATUS' THEN 'EXCLUDED'
            WHEN f.first_reason IS NOT NULL
              OR r.cumulative_units > f.sold_units
              OR r.cumulative_refund > f.line_net_amount THEN 'REJECTED'
            ELSE 'ACCEPTED' END                                              AS outcome,
       (f.returned_at_utc AT TIME ZONE f.processing_zone)::date              AS return_local_date,
       CASE WHEN f.processing_store_code = 'ONLINE' THEN 'ONLINE' ELSE 'IN_STORE' END AS processing_channel_code
FROM first_pass f
LEFT JOIN running r ON r.ingest_row_id = f.ingest_row_id;
