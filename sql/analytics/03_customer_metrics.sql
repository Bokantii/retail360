-- Retail360: customer-level attributes calculated upstream, so Power BI only counts flags.
--   first_order_date  first eligible order (all history)
--   eligible_90d      first order leaves a full 90 days of data after it (avoids right-censoring)
--   repeat_90d        placed a second, different order within 90 days of the first
--   shopper_type      Online + in-store / Online only / In-store only / No purchases

\set ON_ERROR_STOP on

ALTER TABLE analytics.dim_customer
    ADD COLUMN IF NOT EXISTS first_order_date date,
    ADD COLUMN IF NOT EXISTS eligible_90d boolean,
    ADD COLUMN IF NOT EXISTS repeat_90d boolean,
    ADD COLUMN IF NOT EXISTS shopper_type text;

WITH orders AS (
    SELECT customer_key, order_id, min(sale_local_date) AS order_date, min(channel_key) AS channel_key
    FROM analytics.fact_sales
    WHERE customer_key <> -1
    GROUP BY customer_key, order_id
),
firsts AS (
    SELECT customer_key, min(order_date) AS first_order_date,
           count(DISTINCT channel_key) AS channels_used, min(channel_key) AS any_channel
    FROM orders GROUP BY customer_key
),
data_end AS (SELECT max(sale_local_date) AS last_day FROM analytics.fact_sales),
metrics AS (
    SELECT f.customer_key, f.first_order_date,
           f.first_order_date + 90 <= d.last_day AS eligible_90d,
           EXISTS (SELECT 1 FROM orders o
                   WHERE o.customer_key = f.customer_key
                     AND o.order_date > f.first_order_date
                     AND o.order_date <= f.first_order_date + 90) AS repeat_90d,
           CASE WHEN f.channels_used = 2 THEN 'Online + in-store'
                WHEN f.any_channel = 1   THEN 'Online only'
                ELSE 'In-store only' END AS shopper_type
    FROM firsts f CROSS JOIN data_end d
)
UPDATE analytics.dim_customer c
SET first_order_date = m.first_order_date,
    eligible_90d     = m.eligible_90d,
    repeat_90d       = m.repeat_90d AND m.eligible_90d,
    shopper_type     = m.shopper_type
FROM metrics m
WHERE m.customer_key = c.customer_key;

UPDATE analytics.dim_customer
SET eligible_90d = false, repeat_90d = false,
    shopper_type = CASE WHEN customer_key = -1 THEN 'Guest' ELSE 'No purchases' END
WHERE first_order_date IS NULL;
