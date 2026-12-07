-- Retail360: load the generated CSVs into the raw schema.
-- Run from the repo root:  psql -d retail_customer360 -f sql/raw/01_load_raw.sql
--
-- Raw rules: every source column is TEXT (no cleaning, no casting), plus three lineage columns:
--   ingest_row_id   numbered in file order, so we can point at the exact source row
--   source_file     which file the row came from
--   loaded_at       when it was loaded
-- DROP + CREATE makes the script safe to rerun (same input -> same result).

\set ON_ERROR_STOP on

DROP TABLE IF EXISTS raw.stores, raw.products, raw.web_customers, raw.web_orders, raw.web_order_items;

CREATE TABLE raw.stores (
    ingest_row_id   bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    store_code      text,
    store_name      text,
    city            text,
    province        text,
    iana_zone       text,
    source_file     text DEFAULT 'stores.csv',
    loaded_at       timestamptz DEFAULT now()
);

CREATE TABLE raw.products (
    ingest_row_id   bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    sku             text,
    product_name    text,
    category        text,
    brand           text,
    unit_price      text,
    unit_cost       text,
    source_file     text DEFAULT 'products.csv',
    loaded_at       timestamptz DEFAULT now()
);

CREATE TABLE raw.web_customers (
    ingest_row_id     bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    web_customer_id   text,
    loyalty_id        text,
    first_name        text,
    last_name         text,
    email             text,
    city              text,
    province          text,
    segment           text,
    source_updated_at text,
    source_file       text DEFAULT 'web_customers.csv',
    loaded_at         timestamptz DEFAULT now()
);

CREATE TABLE raw.web_orders (
    ingest_row_id     bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    web_order_id      text,
    web_customer_id   text,
    placed_at         text,
    status            text,
    currency          text,
    source_file       text DEFAULT 'web_orders.csv',
    loaded_at         timestamptz DEFAULT now()
);

CREATE TABLE raw.web_order_items (
    ingest_row_id     bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    web_order_id      text,
    line_number       text,
    sku               text,
    quantity          text,
    unit_price        text,
    line_discount     text,
    unit_cost         text,
    source_file       text DEFAULT 'web_order_items.csv',
    loaded_at         timestamptz DEFAULT now()
);

-- \copy reads the file from YOUR machine (paths are relative to where you run psql).
-- The column list tells Postgres which CSV columns map to which table columns;
-- the lineage columns fill themselves in.
\copy raw.stores (store_code, store_name, city, province, iana_zone) FROM 'data/raw/stores.csv' WITH (FORMAT csv, HEADER true)
\copy raw.products (sku, product_name, category, brand, unit_price, unit_cost) FROM 'data/raw/products.csv' WITH (FORMAT csv, HEADER true)
\copy raw.web_customers (web_customer_id, loyalty_id, first_name, last_name, email, city, province, segment, source_updated_at) FROM 'data/raw/web_customers.csv' WITH (FORMAT csv, HEADER true)
\copy raw.web_orders (web_order_id, web_customer_id, placed_at, status, currency) FROM 'data/raw/web_orders.csv' WITH (FORMAT csv, HEADER true)
\copy raw.web_order_items (web_order_id, line_number, sku, quantity, unit_price, line_discount, unit_cost) FROM 'data/raw/web_order_items.csv' WITH (FORMAT csv, HEADER true)

-- Check: these counts must match data/raw/_manifest.json
SELECT 'stores' AS table_name, count(*) AS rows FROM raw.stores
UNION ALL SELECT 'products', count(*) FROM raw.products
UNION ALL SELECT 'web_customers', count(*) FROM raw.web_customers
UNION ALL SELECT 'web_orders', count(*) FROM raw.web_orders
UNION ALL SELECT 'web_order_items', count(*) FROM raw.web_order_items;
