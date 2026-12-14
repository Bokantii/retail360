-- Retail360: web orders and order lines.
-- Every raw row gets exactly one outcome. Order of checks = order of precedence.

\set ON_ERROR_STOP on

DROP TABLE IF EXISTS staging.web_orders_checked, staging.web_order_items_checked CASCADE;

-- ------------------------------------------------------------------ orders
CREATE TABLE staging.web_orders_checked AS
WITH base AS (
    SELECT ingest_row_id,
           trim(web_order_id)                         AS web_order_id,
           nullif(trim(web_customer_id), '')          AS web_customer_id,
           lower(trim(status))                        AS status,
           upper(trim(currency))                      AS currency,
           placed_at                                  AS placed_at_raw,
           -- an instant needs an offset or 'Z'; a bare wall time is not accepted for web orders
           CASE WHEN placed_at ~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(Z|[+-]\d{2}:\d{2})$'
                THEN placed_at::timestamptz END       AS placed_at_utc,
           placed_at ~ '^\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2}$' AS has_no_zone,
           row_number() OVER (PARTITION BY trim(web_order_id) ORDER BY ingest_row_id) AS rn
    FROM raw.web_orders
),
decided AS (
    SELECT b.*,
           CASE
               WHEN rn > 1                                   THEN 'DUPLICATE_KEY'
               WHEN placed_at_utc IS NULL AND has_no_zone    THEN 'MISSING_TZ'
               WHEN placed_at_utc IS NULL                    THEN 'UNPARSEABLE_TIMESTAMP'
               WHEN currency <> 'CAD'                        THEN 'INVALID_CURRENCY'
               WHEN status IN ('cancelled', 'pending')       THEN 'EXCLUDED_STATUS'
               WHEN status <> 'completed'                    THEN 'UNKNOWN_STATUS'
           END AS reason_code
    FROM base b
)
SELECT d.*,
       CASE WHEN rn > 1                          THEN 'DUPLICATE'
            WHEN reason_code = 'EXCLUDED_STATUS' THEN 'EXCLUDED'
            WHEN reason_code IS NOT NULL         THEN 'REJECTED'
            ELSE 'ACCEPTED' END                                         AS outcome,
       'America/Toronto'                                                AS reporting_zone,
       (placed_at_utc AT TIME ZONE 'America/Toronto')::date             AS sale_local_date
FROM decided d;

-- ------------------------------------------------------------------ order lines
CREATE TABLE staging.web_order_items_checked AS
WITH base AS (
    SELECT i.ingest_row_id,
           trim(i.web_order_id)                                                         AS web_order_id,
           CASE WHEN trim(i.line_number) ~ '^\d+$' THEN trim(i.line_number)::int END    AS line_number,
           upper(trim(i.sku))                                                           AS sku,
           CASE WHEN trim(i.quantity) ~ '^-?\d+$' THEN trim(i.quantity)::int END        AS quantity,
           CASE WHEN trim(i.unit_price) ~ '^-?\d+(\.\d{1,2})?$' THEN trim(i.unit_price)::numeric(12,2) END    AS unit_price,
           CASE WHEN trim(i.line_discount) ~ '^-?\d+(\.\d{1,2})?$' THEN trim(i.line_discount)::numeric(12,2) END AS line_discount,
           CASE WHEN trim(i.unit_cost) ~ '^-?\d+(\.\d{1,2})?$' THEN trim(i.unit_cost)::numeric(12,2) END      AS unit_cost,
           -- exact copy of an earlier row (every column identical)
           row_number() OVER (PARTITION BY i.web_order_id, i.line_number, i.sku, i.quantity, i.unit_price,
                                           i.line_discount, i.unit_cost ORDER BY i.ingest_row_id) AS exact_rn,
           -- same order + line number, regardless of the other values
           row_number() OVER (PARTITION BY trim(i.web_order_id), trim(i.line_number) ORDER BY i.ingest_row_id) AS key_rn
    FROM raw.web_order_items i
),
joined AS (
    SELECT b.*,
           o.outcome            AS order_outcome,
           p.sku IS NOT NULL    AS sku_known
    FROM base b
    LEFT JOIN staging.web_orders_checked o ON o.web_order_id = b.web_order_id AND o.outcome <> 'DUPLICATE'
    LEFT JOIN staging.stg_products p        ON p.sku = b.sku
),
decided AS (
    SELECT j.*,
           CASE
               WHEN exact_rn > 1                              THEN 'EXACT_DUPLICATE'
               WHEN key_rn > 1                                THEN 'CONFLICTING_DUPLICATE'
               WHEN order_outcome IS NULL                     THEN 'ORPHAN_LINE'
               WHEN order_outcome = 'REJECTED'                THEN 'PARENT_REJECTED'
               WHEN order_outcome = 'EXCLUDED'                THEN 'PARENT_EXCLUDED'
               WHEN line_number IS NULL                       THEN 'INVALID_LINE_NUMBER'
               WHEN NOT sku_known                             THEN 'UNKNOWN_SKU'
               WHEN quantity IS NULL OR quantity <= 0         THEN 'INVALID_QUANTITY'
               WHEN unit_price IS NULL OR unit_price <= 0     THEN 'INVALID_PRICE'
               WHEN line_discount IS NULL OR line_discount < 0
                    OR line_discount > quantity * unit_price  THEN 'INVALID_DISCOUNT'
           END AS reason_code
    FROM joined j
)
SELECT d.*,
       CASE WHEN reason_code = 'EXACT_DUPLICATE'  THEN 'DUPLICATE'
            WHEN reason_code = 'PARENT_EXCLUDED'  THEN 'EXCLUDED'
            WHEN reason_code IS NOT NULL          THEN 'REJECTED'
            ELSE 'ACCEPTED' END                                   AS outcome,
       quantity * unit_price                                      AS gross_amount,
       quantity * unit_price - line_discount                      AS net_amount
FROM decided d;
