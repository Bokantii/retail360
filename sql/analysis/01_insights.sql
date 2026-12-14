-- Retail360: business questions answered from the star schema.
-- Run any query on its own in pgAdmin. All findings are from SYNTHETIC data: they show the method,
-- not facts about a real retailer.

-- ------------------------------------------------------------------ Q1. Monthly trend by channel
-- Net revenue = merchandise sales (by sale date) - refunds (by return date).
WITH sales AS (
    SELECT d.year_month, ch.channel_name, sum(f.net_sales_amount) AS merchandise_sales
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
SELECT s.year_month, s.channel_name, s.merchandise_sales, coalesce(r.refunds, 0) AS refunds,
       s.merchandise_sales - coalesce(r.refunds, 0) AS net_revenue
FROM sales s
LEFT JOIN refunds r USING (year_month, channel_name)
ORDER BY 1, 2;

-- ------------------------------------------------------------------ Q2. Where are refunds concentrated?
-- Refund rate = refunds on lines sold in that group / merchandise sales of that group
-- (attributed to the original sale, so the rate isn't distorted by timing).
SELECT ch.channel_name, p.category,
       sum(f.net_sales_amount)                                    AS merchandise_sales,
       coalesce(sum(r.refunds), 0)                                AS refunds,
       round(100 * coalesce(sum(r.refunds), 0) / sum(f.net_sales_amount), 1) AS refund_rate_pct
FROM analytics.fact_sales f
JOIN analytics.dim_channel ch USING (channel_key)
JOIN analytics.dim_product p  USING (product_key)
LEFT JOIN (SELECT original_sales_line_key, sum(refund_amount) AS refunds    -- aggregate first: no fan-out
           FROM analytics.fact_returns GROUP BY 1) r
       ON r.original_sales_line_key = f.sales_line_key
GROUP BY 1, 2
ORDER BY refund_rate_pct DESC;

-- ------------------------------------------------------------------ Q3. Top-10% client concentration
WITH client_value AS (
    SELECT f.customer_key, sum(f.net_sales_amount) - coalesce(max(r.refunds), 0) AS net_value
    FROM analytics.fact_sales f
    LEFT JOIN (SELECT customer_key, sum(refund_amount) AS refunds FROM analytics.fact_returns GROUP BY 1) r
           USING (customer_key)
    WHERE f.customer_key <> -1                      -- identified customers only
    GROUP BY f.customer_key
),
ranked AS (
    SELECT *, ntile(10) OVER (ORDER BY net_value DESC) AS decile FROM client_value
)
SELECT count(*) FILTER (WHERE decile = 1)                                        AS top_10pct_clients,
       count(*)                                                                  AS all_identified_clients,
       round(100 * sum(net_value) FILTER (WHERE decile = 1) / sum(net_value), 1) AS top_10pct_share_of_revenue
FROM ranked;

-- ------------------------------------------------------------------ Q4. Do cross-channel clients spend more?
-- (Correlation only: big spenders may simply shop everywhere.)
WITH per_client AS (
    SELECT f.customer_key,
           count(DISTINCT f.channel_key)       AS channels_used,
           sum(f.net_sales_amount)             AS merchandise_sales,
           count(DISTINCT f.order_id)          AS orders
    FROM analytics.fact_sales f
    WHERE f.customer_key <> -1
    GROUP BY 1
)
SELECT CASE WHEN channels_used = 2 THEN 'Online + in-store' ELSE 'Single channel' END AS shopper_type,
       count(*)                                    AS clients,
       round(avg(merchandise_sales), 2)            AS avg_spend_per_client,
       round(avg(orders), 2)                       AS avg_orders_per_client
FROM per_client
GROUP BY 1;

-- ------------------------------------------------------------------ Q5. 90-day repeat purchase rate
-- Denominator: identified customers whose first order leaves a full 90 days of data after it
-- (otherwise they never had the chance to come back: right-censoring).
WITH orders AS (
    SELECT DISTINCT customer_key, order_id, min(sale_local_date) OVER (PARTITION BY order_id) AS order_date
    FROM analytics.fact_sales WHERE customer_key <> -1
),
firsts AS (
    SELECT customer_key, min(order_date) AS first_order_date FROM orders GROUP BY 1
),
data_end AS (SELECT max(sale_local_date) AS last_day FROM analytics.fact_sales)
SELECT count(*)                                                       AS eligible_first_time_buyers,
       count(*) FILTER (WHERE EXISTS (
           SELECT 1 FROM orders o2
           WHERE o2.customer_key = f.customer_key
             AND o2.order_date > f.first_order_date
             AND o2.order_date <= f.first_order_date + 90))           AS came_back_within_90_days,
       round(100.0 * count(*) FILTER (WHERE EXISTS (
           SELECT 1 FROM orders o2
           WHERE o2.customer_key = f.customer_key
             AND o2.order_date > f.first_order_date
             AND o2.order_date <= f.first_order_date + 90)) / count(*), 1) AS repeat_rate_90d_pct
FROM firsts f, data_end
WHERE f.first_order_date + 90 <= data_end.last_day;

-- ------------------------------------------------------------------ Q6. How much of revenue can we tie to a client?
SELECT round(100 * sum(net_sales_amount) FILTER (WHERE customer_key <> -1) / sum(net_sales_amount), 1) AS identified_share_pct,
       round(100 * sum(net_sales_amount) FILTER (WHERE customer_key = -1)  / sum(net_sales_amount), 1) AS guest_share_pct
FROM analytics.fact_sales;

-- ------------------------------------------------------------------ Q7. Data quality: what was left out and why
SELECT * FROM staging.quality_summary WHERE outcome <> 'ACCEPTED';
