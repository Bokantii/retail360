-- Retail360: load the generated CSVs into the raw schema.
-- Run from the repo root:  psql -d retail_customer360 -f sql/raw/01_load_raw.sql
--
-- Raw rules: every source column is TEXT (no cleaning, no casting), plus lineage columns:
--   ingest_row_id  numbered in file order, so any row can be traced to its source line
--   source_file    which file the row came from
--   loaded_at      when it was loaded
-- DROP + CREATE makes the script safe to rerun (same input -> same result).

\set ON_ERROR_STOP on

DROP TABLE IF EXISTS raw.stores, raw.products, raw.web_customers, raw.web_orders, raw.web_order_items,
                     raw.pos_customers, raw.pos_receipts, raw.pos_receipt_items, raw.returns CASCADE;

CREATE TABLE raw.stores (
    ingest_row_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    store_code text, store_name text, city text, province text, iana_zone text,
    source_file text DEFAULT 'stores.csv', loaded_at timestamptz DEFAULT now());

CREATE TABLE raw.products (
    ingest_row_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    sku text, product_name text, category text, brand text, unit_price text, unit_cost text,
    source_file text DEFAULT 'products.csv', loaded_at timestamptz DEFAULT now());

CREATE TABLE raw.web_customers (
    ingest_row_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    web_customer_id text, loyalty_id text, first_name text, last_name text, email text,
    city text, province text, segment text, source_updated_at text,
    source_file text DEFAULT 'web_customers.csv', loaded_at timestamptz DEFAULT now());

CREATE TABLE raw.web_orders (
    ingest_row_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    web_order_id text, web_customer_id text, placed_at text, status text, currency text,
    source_file text DEFAULT 'web_orders.csv', loaded_at timestamptz DEFAULT now());

CREATE TABLE raw.web_order_items (
    ingest_row_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    web_order_id text, line_number text, sku text, quantity text, unit_price text,
    line_discount text, unit_cost text,
    source_file text DEFAULT 'web_order_items.csv', loaded_at timestamptz DEFAULT now());

CREATE TABLE raw.pos_customers (
    ingest_row_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pos_customer_id text, loyalty_id text, first_name text, last_name text, email text,
    city text, province text, segment text, source_updated_at text,
    source_file text DEFAULT 'pos_customers.csv', loaded_at timestamptz DEFAULT now());

CREATE TABLE raw.pos_receipts (
    ingest_row_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    store_code text, terminal_id text, receipt_number text, pos_customer_id text,
    sold_at_local text, utc_offset text, status text, currency text,
    source_file text DEFAULT 'pos_receipts.csv', loaded_at timestamptz DEFAULT now());

CREATE TABLE raw.pos_receipt_items (
    ingest_row_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    store_code text, terminal_id text, receipt_number text, line_number text, sku text,
    quantity text, unit_price text, line_discount text, unit_cost text,
    source_file text DEFAULT 'pos_receipt_items.csv', loaded_at timestamptz DEFAULT now());

CREATE TABLE raw.returns (
    ingest_row_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    return_id text, return_line text, return_source text,
    original_order_id text, original_store_code text, original_terminal_id text,
    original_receipt_number text, original_line_number text,
    processing_store_code text, processed_at text, status text, quantity text, refund_amount text,
    source_file text DEFAULT 'returns.csv', loaded_at timestamptz DEFAULT now());

-- \copy reads the file from your machine; paths are relative to where you run psql (the repo root).
\copy raw.stores (store_code, store_name, city, province, iana_zone) FROM 'data/raw/stores.csv' WITH (FORMAT csv, HEADER true)
\copy raw.products (sku, product_name, category, brand, unit_price, unit_cost) FROM 'data/raw/products.csv' WITH (FORMAT csv, HEADER true)
\copy raw.web_customers (web_customer_id, loyalty_id, first_name, last_name, email, city, province, segment, source_updated_at) FROM 'data/raw/web_customers.csv' WITH (FORMAT csv, HEADER true)
\copy raw.web_orders (web_order_id, web_customer_id, placed_at, status, currency) FROM 'data/raw/web_orders.csv' WITH (FORMAT csv, HEADER true)
\copy raw.web_order_items (web_order_id, line_number, sku, quantity, unit_price, line_discount, unit_cost) FROM 'data/raw/web_order_items.csv' WITH (FORMAT csv, HEADER true)
\copy raw.pos_customers (pos_customer_id, loyalty_id, first_name, last_name, email, city, province, segment, source_updated_at) FROM 'data/raw/pos_customers.csv' WITH (FORMAT csv, HEADER true)
\copy raw.pos_receipts (store_code, terminal_id, receipt_number, pos_customer_id, sold_at_local, utc_offset, status, currency) FROM 'data/raw/pos_receipts.csv' WITH (FORMAT csv, HEADER true)
\copy raw.pos_receipt_items (store_code, terminal_id, receipt_number, line_number, sku, quantity, unit_price, line_discount, unit_cost) FROM 'data/raw/pos_receipt_items.csv' WITH (FORMAT csv, HEADER true)
\copy raw.returns (return_id, return_line, return_source, original_order_id, original_store_code, original_terminal_id, original_receipt_number, original_line_number, processing_store_code, processed_at, status, quantity, refund_amount) FROM 'data/raw/returns.csv' WITH (FORMAT csv, HEADER true)

-- Row counts: these must match data/raw/_manifest.json (the tests check this automatically)
SELECT 'stores' AS table_name, count(*) AS rows FROM raw.stores
UNION ALL SELECT 'products', count(*) FROM raw.products
UNION ALL SELECT 'web_customers', count(*) FROM raw.web_customers
UNION ALL SELECT 'web_orders', count(*) FROM raw.web_orders
UNION ALL SELECT 'web_order_items', count(*) FROM raw.web_order_items
UNION ALL SELECT 'pos_customers', count(*) FROM raw.pos_customers
UNION ALL SELECT 'pos_receipts', count(*) FROM raw.pos_receipts
UNION ALL SELECT 'pos_receipt_items', count(*) FROM raw.pos_receipt_items
UNION ALL SELECT 'returns', count(*) FROM raw.returns;
