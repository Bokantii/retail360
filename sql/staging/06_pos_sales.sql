-- Retail360: store (POS) receipts and receipt lines.
-- A receipt number is only unique within a store + terminal, so the key is all three.
-- POS clocks send local wall time (and sometimes an offset); the timezone policy function
-- turns that into a real instant or a reason code.

\set ON_ERROR_STOP on

DROP TABLE IF EXISTS staging.pos_receipts_checked, staging.pos_receipt_items_checked CASCADE;

-- ------------------------------------------------------------------ receipts
CREATE TABLE staging.pos_receipts_checked AS
WITH base AS (
    SELECT r.ingest_row_id,
           upper(trim(r.store_code))                         AS store_code,       -- 'tor01 ' -> 'TOR01'
           r.store_code <> upper(trim(r.store_code))         AS store_code_was_fixed,
           trim(r.terminal_id)                               AS terminal_id,
           trim(r.receipt_number)                            AS receipt_number,
           nullif(trim(r.pos_customer_id), '')               AS pos_customer_id,
           lower(trim(r.status))                             AS status,
           upper(trim(r.currency))                           AS currency,
           r.sold_at_local                                   AS sold_at_raw,
           nullif(trim(r.utc_offset), '')                    AS utc_offset,
           CASE WHEN trim(r.sold_at_local) ~ '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$'
                THEN trim(r.sold_at_local)::timestamp END    AS sold_at_local,
           s.iana_zone                                       AS store_zone,
           row_number() OVER (PARTITION BY upper(trim(r.store_code)), trim(r.terminal_id), trim(r.receipt_number)
                              ORDER BY r.ingest_row_id)      AS rn
    FROM raw.pos_receipts r
    LEFT JOIN staging.stg_stores s
           ON s.store_code = upper(trim(r.store_code)) AND s.store_code <> 'ONLINE'
),
timed AS (
    SELECT b.*, tz.instant AS sold_at_utc, tz.reason_code AS tz_reason
    FROM base b
    LEFT JOIN LATERAL staging.resolve_local_time(b.sold_at_local, b.store_zone, b.utc_offset) tz ON true
),
decided AS (
    SELECT t.*,
           CASE
               WHEN rn > 1                               THEN 'DUPLICATE_KEY'
               WHEN store_zone IS NULL                   THEN 'UNKNOWN_STORE'
               WHEN tz_reason IS NOT NULL                THEN tz_reason
               WHEN currency <> 'CAD'                    THEN 'INVALID_CURRENCY'
               WHEN status = 'voided'                    THEN 'EXCLUDED_STATUS'
               WHEN status <> 'completed'                THEN 'UNKNOWN_STATUS'
           END AS reason_code
    FROM timed t
)
SELECT d.*,
       CASE WHEN rn > 1                          THEN 'DUPLICATE'
            WHEN reason_code = 'EXCLUDED_STATUS' THEN 'EXCLUDED'
            WHEN reason_code IS NOT NULL         THEN 'REJECTED'
            ELSE 'ACCEPTED' END                                       AS outcome,
       (sold_at_utc AT TIME ZONE store_zone)::date                   AS sale_local_date
FROM decided d;

-- ------------------------------------------------------------------ receipt lines
CREATE TABLE staging.pos_receipt_items_checked AS
WITH base AS (
    SELECT i.ingest_row_id,
           upper(trim(i.store_code))                                                    AS store_code,
           trim(i.terminal_id)                                                          AS terminal_id,
           trim(i.receipt_number)                                                       AS receipt_number,
           CASE WHEN trim(i.line_number) ~ '^\d+$' THEN trim(i.line_number)::int END    AS line_number,
           upper(trim(i.sku))                                                           AS sku,
           CASE WHEN trim(i.quantity) ~ '^-?\d+$' THEN trim(i.quantity)::int END        AS quantity,
           CASE WHEN trim(i.unit_price) ~ '^-?\d+(\.\d{1,2})?$' THEN trim(i.unit_price)::numeric(12,2) END    AS unit_price,
           CASE WHEN trim(i.line_discount) ~ '^-?\d+(\.\d{1,2})?$' THEN trim(i.line_discount)::numeric(12,2) END AS line_discount,
           CASE WHEN trim(i.unit_cost) ~ '^-?\d+(\.\d{1,2})?$' THEN trim(i.unit_cost)::numeric(12,2) END      AS unit_cost,
           row_number() OVER (PARTITION BY i.store_code, i.terminal_id, i.receipt_number, i.line_number, i.sku,
                                           i.quantity, i.unit_price, i.line_discount, i.unit_cost
                              ORDER BY i.ingest_row_id)                                 AS exact_rn,
           row_number() OVER (PARTITION BY upper(trim(i.store_code)), trim(i.terminal_id), trim(i.receipt_number),
                                           trim(i.line_number) ORDER BY i.ingest_row_id) AS key_rn
    FROM raw.pos_receipt_items i
),
joined AS (
    SELECT b.*, r.outcome AS receipt_outcome, p.sku IS NOT NULL AS sku_known
    FROM base b
    LEFT JOIN staging.pos_receipts_checked r
           ON r.store_code = b.store_code AND r.terminal_id = b.terminal_id
          AND r.receipt_number = b.receipt_number AND r.outcome <> 'DUPLICATE'
    LEFT JOIN staging.stg_products p ON p.sku = b.sku
),
decided AS (
    SELECT j.*,
           CASE
               WHEN exact_rn > 1                              THEN 'EXACT_DUPLICATE'
               WHEN key_rn > 1                                THEN 'CONFLICTING_DUPLICATE'
               WHEN receipt_outcome IS NULL                   THEN 'ORPHAN_LINE'
               WHEN receipt_outcome = 'REJECTED'              THEN 'PARENT_REJECTED'
               WHEN receipt_outcome = 'EXCLUDED'              THEN 'PARENT_EXCLUDED'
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
