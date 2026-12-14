-- Retail360: dimensions of the star schema.
-- Surrogate keys (integers) are assigned in a fixed order, so reruns on the same data give the
-- same keys. Business keys (SKU, store code, canonical customer ID) are kept for lineage.
-- dim_customer deliberately holds NO names or emails: the reporting model stays PII-safe.
-- SCD Type 1: attributes are overwritten with the latest values (history not kept in this MVP).

\set ON_ERROR_STOP on

DROP TABLE IF EXISTS analytics.fact_returns, analytics.fact_sales,
                     analytics.dim_date, analytics.dim_store, analytics.dim_product,
                     analytics.dim_channel, analytics.dim_customer CASCADE;

-- ------------------------------------------------------------------ channel
CREATE TABLE analytics.dim_channel (
    channel_key   int PRIMARY KEY,
    channel_code  text NOT NULL UNIQUE,
    channel_name  text NOT NULL
);
INSERT INTO analytics.dim_channel VALUES (1, 'ONLINE', 'Online'), (2, 'IN_STORE', 'In-store');

-- ------------------------------------------------------------------ store (+ virtual Online store)
CREATE TABLE analytics.dim_store AS
SELECT row_number() OVER (ORDER BY store_code = 'ONLINE', store_code)::int AS store_key,
       store_code, store_name, coalesce(city, 'Online') AS city, coalesce(province, 'Online') AS province,
       iana_zone, store_code = 'ONLINE' AS is_online
FROM staging.stg_stores;
ALTER TABLE analytics.dim_store ADD PRIMARY KEY (store_key), ADD UNIQUE (store_code);

-- ------------------------------------------------------------------ product
CREATE TABLE analytics.dim_product AS
SELECT row_number() OVER (ORDER BY sku)::int AS product_key,
       sku, product_name, category, brand, unit_price AS current_unit_price
FROM staging.stg_products;
ALTER TABLE analytics.dim_product ADD PRIMARY KEY (product_key), ADD UNIQUE (sku);

-- ------------------------------------------------------------------ customer
CREATE TABLE analytics.dim_customer AS
WITH latest AS (      -- attributes from the most recently updated source record
    SELECT DISTINCT ON (canonical_customer_id)
           canonical_customer_id, city, province, segment
    FROM staging.customer_identity_map
    ORDER BY canonical_customer_id, source_updated_at DESC NULLS LAST, source_system
),
summary AS (
    SELECT canonical_customer_id,
           bool_or(loyalty_id IS NOT NULL)                           AS has_loyalty,
           string_agg(DISTINCT source_system, '+' ORDER BY source_system) AS source_systems,
           max(match_rule)                                           AS match_rule
    FROM staging.customer_identity_map
    GROUP BY canonical_customer_id
)
SELECT row_number() OVER (ORDER BY l.canonical_customer_id)::int AS customer_key,
       l.canonical_customer_id, l.city, l.province, l.segment,
       s.has_loyalty, s.source_systems, s.match_rule, true AS is_identified
FROM latest l JOIN summary s USING (canonical_customer_id)
UNION ALL
SELECT -1, 'UNKNOWN', 'Unknown', 'Unknown', 'Guest', false, 'NONE', 'GUEST', false;  -- guests / unresolved
ALTER TABLE analytics.dim_customer ADD PRIMARY KEY (customer_key), ADD UNIQUE (canonical_customer_id);

-- ------------------------------------------------------------------ date (continuous, no gaps)
CREATE TABLE analytics.dim_date AS
WITH bounds AS (
    SELECT least(min(s.sale_local_date), (SELECT min(return_local_date) FROM staging.returns_checked WHERE outcome = 'ACCEPTED')) AS first_day,
           greatest(max(s.sale_local_date), (SELECT max(return_local_date) FROM staging.returns_checked WHERE outcome = 'ACCEPTED')) AS last_day
    FROM staging.int_sales_unified s
)
SELECT to_char(d, 'YYYYMMDD')::int          AS date_key,
       d::date                              AS calendar_date,
       extract(year FROM d)::int            AS year,
       extract(quarter FROM d)::int         AS quarter,
       extract(month FROM d)::int           AS month_number,
       to_char(d, 'Mon')                    AS month_name,
       to_char(d, 'YYYY-MM')                AS year_month,
       extract(isodow FROM d)::int          AS day_of_week,       -- 1 = Monday
       to_char(d, 'Dy')                     AS day_name,
       extract(isodow FROM d) IN (6, 7)     AS is_weekend
FROM bounds, generate_series(first_day, last_day, interval '1 day') AS d;
ALTER TABLE analytics.dim_date ADD PRIMARY KEY (date_key), ADD UNIQUE (calendar_date);
