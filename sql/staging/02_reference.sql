-- Retail360: stores and products.
-- Pattern used in every staging file:
--   <table>_checked  = every raw row, cleaned and typed, with an outcome + reason_code
--   stg_<table>      = only the ACCEPTED rows (what later steps use)

\set ON_ERROR_STOP on

DROP TABLE IF EXISTS staging.stores_checked, staging.products_checked CASCADE;

CREATE TABLE staging.stores_checked AS
WITH base AS (
    SELECT ingest_row_id,
           upper(trim(store_code))       AS store_code,
           trim(store_name)              AS store_name,
           nullif(trim(city), '')        AS city,
           nullif(trim(province), '')    AS province,
           trim(iana_zone)               AS iana_zone,
           row_number() OVER (PARTITION BY upper(trim(store_code)) ORDER BY ingest_row_id) AS rn
    FROM raw.stores
)
SELECT b.*,
       CASE WHEN rn > 1 THEN 'DUPLICATE'
            WHEN NOT EXISTS (SELECT 1 FROM pg_timezone_names z WHERE z.name = b.iana_zone) THEN 'REJECTED'
            ELSE 'ACCEPTED' END                                                     AS outcome,
       CASE WHEN rn > 1 THEN 'DUPLICATE_KEY'
            WHEN NOT EXISTS (SELECT 1 FROM pg_timezone_names z WHERE z.name = b.iana_zone) THEN 'UNKNOWN_ZONE'
       END                                                                          AS reason_code
FROM base b;

CREATE TABLE staging.products_checked AS
WITH base AS (
    SELECT ingest_row_id,
           upper(trim(sku))                AS sku,
           trim(product_name)              AS product_name,
           initcap(trim(category))         AS category,      -- 'womenswear  ' -> 'Womenswear'
           trim(brand)                     AS brand,
           CASE WHEN trim(unit_price) ~ '^\d+(\.\d{1,2})?$' THEN trim(unit_price)::numeric(12,2) END AS unit_price,
           CASE WHEN trim(unit_cost)  ~ '^\d+(\.\d{1,2})?$' THEN trim(unit_cost)::numeric(12,2)  END AS unit_cost,
           category <> initcap(trim(category))                                                     AS category_was_fixed,
           row_number() OVER (PARTITION BY upper(trim(sku)) ORDER BY ingest_row_id)                AS rn
    FROM raw.products
)
SELECT b.*,
       CASE WHEN rn > 1 THEN 'DUPLICATE'
            WHEN unit_price IS NULL OR unit_price <= 0 OR unit_cost IS NULL OR unit_cost < 0 THEN 'REJECTED'
            ELSE 'ACCEPTED' END AS outcome,
       CASE WHEN rn > 1 THEN 'DUPLICATE_KEY'
            WHEN unit_price IS NULL OR unit_price <= 0 OR unit_cost IS NULL OR unit_cost < 0 THEN 'INVALID_PRICE'
       END AS reason_code
FROM base b;

CREATE VIEW staging.stg_stores   AS SELECT * FROM staging.stores_checked   WHERE outcome = 'ACCEPTED';
CREATE VIEW staging.stg_products AS SELECT * FROM staging.products_checked WHERE outcome = 'ACCEPTED';
