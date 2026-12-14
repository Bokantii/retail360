-- Retail360: fact tables.
--   fact_sales    one row per accepted order line (web + store)
--   fact_returns  one row per accepted return event (a line can have several)
-- Returns are a separate fact: they happen on their own date, at their own location, and one
-- sale line can have more than one. Refunds are reported on the return date.
-- Monetary values are frozen as they were at the time of the event.

\set ON_ERROR_STOP on

DROP TABLE IF EXISTS analytics.fact_returns, analytics.fact_sales CASCADE;

-- ------------------------------------------------------------------ fact_sales
CREATE TABLE analytics.fact_sales AS
SELECT row_number() OVER (ORDER BY s.sales_line_id)::int  AS sales_line_key,
       s.sales_line_id,                                    -- natural key, e.g. POS-TOR01-T2-000123#1
       s.global_order_id                                   AS order_id,
       s.line_number,
       s.source_system,
       to_char(s.sale_local_date, 'YYYYMMDD')::int         AS date_key,
       coalesce(c.customer_key, -1)                        AS customer_key,
       p.product_key,
       st.store_key,
       ch.channel_key,
       s.sold_at_utc,
       s.sale_local_date,
       s.units,
       s.unit_price,
       s.gross_amount,
       s.discount_amount,
       s.net_sales_amount,
       s.unit_cost,
       (s.units * s.unit_cost)::numeric(12,2)              AS cogs_amount,
       s.raw_line_file,
       s.raw_line_row_id
FROM staging.int_sales_unified s
LEFT JOIN analytics.dim_customer c  ON c.canonical_customer_id = s.canonical_customer_id
JOIN analytics.dim_product p        ON p.sku = s.sku
JOIN analytics.dim_store st         ON st.store_code = s.store_code
JOIN analytics.dim_channel ch       ON ch.channel_code = s.channel_code;

ALTER TABLE analytics.fact_sales
    ADD PRIMARY KEY (sales_line_key),
    ADD UNIQUE (sales_line_id),
    ADD FOREIGN KEY (date_key)     REFERENCES analytics.dim_date (date_key),
    ADD FOREIGN KEY (customer_key) REFERENCES analytics.dim_customer (customer_key),
    ADD FOREIGN KEY (product_key)  REFERENCES analytics.dim_product (product_key),
    ADD FOREIGN KEY (store_key)    REFERENCES analytics.dim_store (store_key),
    ADD FOREIGN KEY (channel_key)  REFERENCES analytics.dim_channel (channel_key);

-- ------------------------------------------------------------------ fact_returns
CREATE TABLE analytics.fact_returns AS
SELECT row_number() OVER (ORDER BY r.return_id, r.return_line)::int AS return_line_key,
       r.return_id || '#' || r.return_line                 AS return_line_id,
       fs.sales_line_key                                   AS original_sales_line_key,   -- audit link, not used in Power BI
       fs.order_id                                         AS original_order_id,
       to_char(r.return_local_date, 'YYYYMMDD')::int       AS return_date_key,
       fs.date_key                                         AS original_sale_date_key,
       fs.customer_key,                                    -- attributed to the original sale...
       fs.product_key,
       fs.store_key,                                       -- ...including the store it was sold in
       fs.channel_key,
       ps.store_key                                        AS processing_store_key,      -- where it came back
       pc.channel_key                                      AS processing_channel_key,
       r.returned_at_utc,
       r.return_local_date,
       r.returned_units,
       r.refund_amount,
       r.ingest_row_id                                     AS raw_row_id
FROM staging.returns_checked r
JOIN analytics.fact_sales fs   ON fs.sales_line_id = r.sales_line_id
JOIN analytics.dim_store ps    ON ps.store_code = r.processing_store_code
JOIN analytics.dim_channel pc  ON pc.channel_code = r.processing_channel_code
WHERE r.outcome = 'ACCEPTED';

ALTER TABLE analytics.fact_returns
    ADD PRIMARY KEY (return_line_key),
    ADD UNIQUE (return_line_id),
    ADD FOREIGN KEY (original_sales_line_key) REFERENCES analytics.fact_sales (sales_line_key),
    ADD FOREIGN KEY (return_date_key)         REFERENCES analytics.dim_date (date_key),
    ADD FOREIGN KEY (customer_key)            REFERENCES analytics.dim_customer (customer_key),
    ADD FOREIGN KEY (product_key)             REFERENCES analytics.dim_product (product_key),
    ADD FOREIGN KEY (store_key)               REFERENCES analytics.dim_store (store_key),
    ADD FOREIGN KEY (channel_key)             REFERENCES analytics.dim_channel (channel_key),
    ADD FOREIGN KEY (processing_store_key)    REFERENCES analytics.dim_store (store_key);
