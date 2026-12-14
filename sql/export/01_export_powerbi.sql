-- Retail360: export the star schema to CSV for Power BI (Power BI runs in a Windows VM, so it
-- reads files instead of connecting to the database on the Mac).
-- Output folder: exports/ (created by run_pipeline.sh, not committed to git)

\set ON_ERROR_STOP on

\copy (SELECT * FROM analytics.dim_date     ORDER BY date_key)        TO 'exports/dim_date.csv'     WITH (FORMAT csv, HEADER true)
\copy (SELECT * FROM analytics.dim_customer ORDER BY customer_key)    TO 'exports/dim_customer.csv' WITH (FORMAT csv, HEADER true)
\copy (SELECT * FROM analytics.dim_product  ORDER BY product_key)     TO 'exports/dim_product.csv'  WITH (FORMAT csv, HEADER true)
\copy (SELECT * FROM analytics.dim_store    ORDER BY store_key)       TO 'exports/dim_store.csv'    WITH (FORMAT csv, HEADER true)
\copy (SELECT * FROM analytics.dim_channel  ORDER BY channel_key)     TO 'exports/dim_channel.csv'  WITH (FORMAT csv, HEADER true)
\copy (SELECT sales_line_key, order_id, date_key, customer_key, product_key, store_key, channel_key, units, unit_price, gross_amount, discount_amount, net_sales_amount, cogs_amount FROM analytics.fact_sales ORDER BY sales_line_key) TO 'exports/fact_sales.csv' WITH (FORMAT csv, HEADER true)
\copy (SELECT return_line_key, original_order_id, return_date_key, original_sale_date_key, customer_key, product_key, store_key, channel_key, processing_store_key, processing_channel_key, returned_units, refund_amount FROM analytics.fact_returns ORDER BY return_line_key) TO 'exports/fact_returns.csv' WITH (FORMAT csv, HEADER true)
\copy (SELECT * FROM audit.kpi_reference) TO 'exports/kpi_reference.csv' WITH (FORMAT csv, HEADER true)
\copy (SELECT * FROM staging.quality_summary) TO 'exports/quality_summary.csv' WITH (FORMAT csv, HEADER true)
\copy (SELECT * FROM audit.order_value_stats) TO 'exports/order_value_stats.csv' WITH (FORMAT csv, HEADER true)
\copy (SELECT * FROM audit.test_results ORDER BY test_group, test_name) TO 'exports/test_results.csv' WITH (FORMAT csv, HEADER true)
