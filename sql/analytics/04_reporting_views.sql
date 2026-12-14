-- Retail360: business-friendly reporting views.
-- Same numbers as the star schema, but with plain-English column names a business user can read
-- without knowing the model. Query them directly, e.g.
--   SELECT * FROM analytics.v_monthly_performance WHERE "Month" = '2025-12';

\set ON_ERROR_STOP on

-- ------------------------------------------------------------------ monthly results by channel
-- Sales on their sale date, refunds on their return date (both local business dates).
CREATE OR REPLACE VIEW analytics.v_monthly_performance AS
WITH sales AS (
    SELECT d.year_month, ch.channel_name,
           sum(f.net_sales_amount) AS merchandise_sales, count(DISTINCT f.order_id) AS orders,
           sum(f.units) AS units
    FROM analytics.fact_sales f
    JOIN analytics.dim_date d USING (date_key)
    JOIN analytics.dim_channel ch USING (channel_key)
    GROUP BY 1, 2
),
refunds AS (
    SELECT d.year_month, ch.channel_name, sum(r.refund_amount) AS refunds
    FROM analytics.fact_returns r
    JOIN analytics.dim_date d ON d.date_key = r.return_date_key
    JOIN analytics.dim_channel ch ON ch.channel_key = r.channel_key
    GROUP BY 1, 2
)
SELECT s.year_month                                        AS "Month",
       s.channel_name                                      AS "Channel",
       s.merchandise_sales                                 AS "Merchandise sales (CAD)",
       coalesce(r.refunds, 0)                              AS "Refunds (CAD)",
       s.merchandise_sales - coalesce(r.refunds, 0)        AS "Net revenue (CAD)",
       s.orders                                            AS "Orders",
       round(s.merchandise_sales / s.orders, 2)            AS "Average order value (CAD)",
       s.units                                             AS "Units sold"
FROM sales s
LEFT JOIN refunds r USING (year_month, channel_name)
ORDER BY 1, 2;

-- ------------------------------------------------------------------ store scorecard
-- Refund rate here = refunds on items sold at that store / that store's sales (all history).
CREATE OR REPLACE VIEW analytics.v_store_performance AS
WITH line_refunds AS (
    SELECT original_sales_line_key, sum(refund_amount) AS refunds
    FROM analytics.fact_returns GROUP BY 1
)
SELECT st.store_name                                                        AS "Store",
       st.city                                                              AS "City",
       sum(f.net_sales_amount)                                              AS "Merchandise sales (CAD)",
       coalesce(sum(lr.refunds), 0)                                         AS "Refunds (CAD)",
       sum(f.net_sales_amount) - coalesce(sum(lr.refunds), 0)               AS "Net revenue (CAD)",
       round(100 * coalesce(sum(lr.refunds), 0) / sum(f.net_sales_amount), 1) AS "Refund rate (%)",
       count(DISTINCT f.order_id)                                           AS "Orders",
       round(sum(f.net_sales_amount) / count(DISTINCT f.order_id), 2)       AS "Average order value (CAD)"
FROM analytics.fact_sales f
JOIN analytics.dim_store st USING (store_key)
LEFT JOIN line_refunds lr ON lr.original_sales_line_key = f.sales_line_key
GROUP BY st.store_name, st.city
ORDER BY 3 DESC;

-- ------------------------------------------------------------------ client segments
CREATE OR REPLACE VIEW analytics.v_client_segments AS
SELECT c.shopper_type                                                       AS "Shopper type",
       count(DISTINCT c.customer_key)                                       AS "Clients",
       round(sum(f.net_sales_amount) / count(DISTINCT c.customer_key), 2)   AS "Average spend per client (CAD)",
       round(100.0 * count(DISTINCT c.customer_key) FILTER (WHERE c.repeat_90d)
             / nullif(count(DISTINCT c.customer_key) FILTER (WHERE c.eligible_90d), 0), 1)
                                                                            AS "Bought again within 90 days (%)"
FROM analytics.dim_customer c
JOIN analytics.fact_sales f USING (customer_key)
WHERE c.is_identified
GROUP BY c.shopper_type
ORDER BY 3 DESC;
