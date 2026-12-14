-- Retail360: descriptive statistics of order value, calculated in SQL.
-- python/profile_and_reconcile.py recalculates the same numbers with pandas from the exported
-- tables and checks they agree (SQL / Python consistency).
-- Order value = merchandise sales of one order (sum of its accepted lines).

\set ON_ERROR_STOP on

DROP TABLE IF EXISTS audit.order_value_stats;

CREATE TABLE audit.order_value_stats AS
WITH orders AS (
    SELECT f.order_id, ch.channel_name, st.store_code, sum(f.net_sales_amount) AS order_value
    FROM analytics.fact_sales f
    JOIN analytics.dim_channel ch USING (channel_key)
    JOIN analytics.dim_store st   USING (store_key)
    GROUP BY f.order_id, ch.channel_name, st.store_code
),
scoped AS (
    SELECT 'All' AS scope, order_value FROM orders
    UNION ALL SELECT 'Channel: ' || channel_name, order_value FROM orders
    UNION ALL SELECT 'Store: ' || store_code, order_value FROM orders
)
SELECT scope,
       count(*)                                                              AS orders,
       round(avg(order_value), 2)                                            AS mean,
       round(stddev_samp(order_value), 2)                                    AS std_dev,
       min(order_value)                                                      AS min,
       round(percentile_cont(0.25) WITHIN GROUP (ORDER BY order_value)::numeric, 2) AS p25,
       round(percentile_cont(0.50) WITHIN GROUP (ORDER BY order_value)::numeric, 2) AS median,
       round(percentile_cont(0.75) WITHIN GROUP (ORDER BY order_value)::numeric, 2) AS p75,
       round(percentile_cont(0.90) WITHIN GROUP (ORDER BY order_value)::numeric, 2) AS p90,
       max(order_value)                                                      AS max
FROM scoped
GROUP BY scope
ORDER BY CASE WHEN scope = 'All' THEN 0 ELSE 1 END, scope;

SELECT * FROM audit.order_value_stats;
