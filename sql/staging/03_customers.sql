-- Retail360: web and store (POS) customers.
-- Cleaning: trim, lowercase emails, blank -> NULL, parse the update timestamp.
-- Duplicates: several rows for the same customer ID -> keep the most recently updated one.
--   EXACT_DUPLICATE     identical copy (an export retried)
--   SUPERSEDED_VERSION  older version of the same customer (kept out, not an error)

\set ON_ERROR_STOP on

DROP TABLE IF EXISTS staging.web_customers_checked, staging.pos_customers_checked CASCADE;

CREATE TABLE staging.web_customers_checked AS
WITH base AS (
    SELECT ingest_row_id,
           trim(web_customer_id)                          AS customer_id,
           nullif(upper(trim(loyalty_id)), '')            AS loyalty_id,
           lower(trim(email))                             AS email_norm,
           email <> lower(trim(email))                    AS email_was_fixed,
           initcap(trim(city))                            AS city,
           upper(trim(province))                          AS province,
           initcap(trim(segment))                         AS segment,
           CASE WHEN source_updated_at ~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(Z|[+-]\d{2}:\d{2})$'
                THEN source_updated_at::timestamptz END   AS source_updated_at,
           md5(concat_ws('|', web_customer_id, loyalty_id, first_name, last_name, email, city,
                         province, segment, source_updated_at)) AS row_hash
    FROM raw.web_customers
),
ranked AS (
    SELECT b.*,
           row_number() OVER (PARTITION BY customer_id ORDER BY source_updated_at DESC NULLS LAST, ingest_row_id) AS rn,
           first_value(row_hash) OVER (PARTITION BY customer_id ORDER BY source_updated_at DESC NULLS LAST, ingest_row_id) AS kept_hash
    FROM base b
)
SELECT r.*,
       CASE WHEN rn > 1 THEN 'DUPLICATE'
            WHEN customer_id IS NULL OR customer_id = '' THEN 'REJECTED'
            ELSE 'ACCEPTED' END AS outcome,
       CASE WHEN rn > 1 AND row_hash = kept_hash THEN 'EXACT_DUPLICATE'
            WHEN rn > 1 THEN 'SUPERSEDED_VERSION'
            WHEN customer_id IS NULL OR customer_id = '' THEN 'MISSING_KEY'
       END AS reason_code
FROM ranked r;

CREATE TABLE staging.pos_customers_checked AS
WITH base AS (
    SELECT ingest_row_id,
           trim(pos_customer_id)                          AS customer_id,
           nullif(upper(trim(loyalty_id)), '')            AS loyalty_id,
           lower(trim(email))                             AS email_norm,
           email <> lower(trim(email))                    AS email_was_fixed,
           initcap(trim(city))                            AS city,
           upper(trim(province))                          AS province,
           initcap(trim(segment))                         AS segment,
           CASE WHEN source_updated_at ~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(Z|[+-]\d{2}:\d{2})$'
                THEN source_updated_at::timestamptz END   AS source_updated_at,
           md5(concat_ws('|', pos_customer_id, loyalty_id, first_name, last_name, email, city,
                         province, segment, source_updated_at)) AS row_hash
    FROM raw.pos_customers
),
ranked AS (
    SELECT b.*,
           row_number() OVER (PARTITION BY customer_id ORDER BY source_updated_at DESC NULLS LAST, ingest_row_id) AS rn,
           first_value(row_hash) OVER (PARTITION BY customer_id ORDER BY source_updated_at DESC NULLS LAST, ingest_row_id) AS kept_hash
    FROM base b
)
SELECT r.*,
       CASE WHEN rn > 1 THEN 'DUPLICATE'
            WHEN customer_id IS NULL OR customer_id = '' THEN 'REJECTED'
            ELSE 'ACCEPTED' END AS outcome,
       CASE WHEN rn > 1 AND row_hash = kept_hash THEN 'EXACT_DUPLICATE'
            WHEN rn > 1 THEN 'SUPERSEDED_VERSION'
            WHEN customer_id IS NULL OR customer_id = '' THEN 'MISSING_KEY'
       END AS reason_code
FROM ranked r;

CREATE VIEW staging.stg_web_customers AS SELECT * FROM staging.web_customers_checked WHERE outcome = 'ACCEPTED';
CREATE VIEW staging.stg_pos_customers AS SELECT * FROM staging.pos_customers_checked WHERE outcome = 'ACCEPTED';
