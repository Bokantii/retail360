-- Retail360: KPI reference numbers, calculated independently in SQL.
-- Power BI must show exactly these values (to the cent) for the same filters.
-- Rules: sales are dated by sale date, refunds by return date; refunds belong to the store,
-- channel and category of the ORIGINAL sale.

\set ON_ERROR_STOP on

DROP TABLE IF EXISTS audit.kpi_reference;

CREATE TABLE audit.kpi_reference AS
WITH s AS (
    SELECT f.*, st.store_code, ch.channel_name, d.year_month, p.category
    FROM analytics.fact_sales f
    JOIN analytics.dim_store st   USING (store_key)
    JOIN analytics.dim_channel ch USING (channel_key)
    JOIN analytics.dim_date d     USING (date_key)
    JOIN analytics.dim_product p  USING (product_key)
),
r AS (
    SELECT f.*, st.store_code, ch.channel_name, d.year_month, p.category
    FROM analytics.fact_returns f
    JOIN analytics.dim_store st   ON st.store_key = f.store_key
    JOIN analytics.dim_channel ch ON ch.channel_key = f.channel_key
    JOIN analytics.dim_date d     ON d.date_key = f.return_date_key
    JOIN analytics.dim_product p  ON p.product_key = f.product_key
),
scoped_sales AS (
    SELECT 'All' AS scope, s.* FROM s
    UNION ALL SELECT 'Store: ' || store_code, s.* FROM s
    UNION ALL SELECT 'Channel: ' || channel_name, s.* FROM s
    UNION ALL SELECT 'Month: ' || year_month, s.* FROM s WHERE year_month IN ('2025-11', '2025-12', '2026-01')
    UNION ALL SELECT 'Category: ' || category, s.* FROM s
),
scoped_returns AS (
    SELECT 'All' AS scope, r.* FROM r
    UNION ALL SELECT 'Store: ' || store_code, r.* FROM r
    UNION ALL SELECT 'Channel: ' || channel_name, r.* FROM r
    UNION ALL SELECT 'Month: ' || year_month, r.* FROM r WHERE year_month IN ('2025-11', '2025-12', '2026-01')
    UNION ALL SELECT 'Category: ' || category, r.* FROM r
),
sales AS (
    SELECT scope,
           sum(units)              AS units,
           sum(gross_amount)       AS gross_sales,
           sum(discount_amount)    AS discounts,
           sum(net_sales_amount)   AS merchandise_sales,
           sum(cogs_amount)        AS cogs,
           count(DISTINCT order_id) AS orders
    FROM scoped_sales GROUP BY scope
),
refunds AS (
    SELECT scope, sum(refund_amount) AS refunds, sum(returned_units) AS returned_units
    FROM scoped_returns GROUP BY scope
)
SELECT coalesce(s.scope, r.scope)                                    AS scope,
       coalesce(s.units, 0)                                          AS units,
       coalesce(s.gross_sales, 0)                                    AS gross_sales,
       coalesce(s.discounts, 0)                                      AS discounts,
       coalesce(s.merchandise_sales, 0)                              AS merchandise_sales,
       coalesce(r.refunds, 0)                                        AS refunds,
       coalesce(s.merchandise_sales, 0) - coalesce(r.refunds, 0)     AS net_revenue,
       coalesce(s.cogs, 0)                                           AS cogs,
       coalesce(s.merchandise_sales, 0) - coalesce(s.cogs, 0)        AS gross_margin,
       coalesce(s.orders, 0)                                         AS orders,
       round(s.merchandise_sales / nullif(s.orders, 0), 2)           AS average_order_value,
       coalesce(r.returned_units, 0)                                 AS returned_units
FROM sales s
FULL JOIN refunds r ON r.scope = s.scope
ORDER BY CASE WHEN coalesce(s.scope, r.scope) = 'All' THEN 0 ELSE 1 END, 1;

SELECT scope, merchandise_sales, refunds, net_revenue, orders, average_order_value
FROM audit.kpi_reference;
