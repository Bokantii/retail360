# Power BI build guide

Build window: Parallels trial, Jan 4–17. Allow about 6–8 hours. Before starting, run
`./run_pipeline.sh` on the Mac and copy the whole `exports/` folder into the Windows VM
(Parallels shares the Mac's folders, or use a USB stick or OneDrive).

## 1. Load the data (Get Data → Text/CSV)

Load these 7 files: `dim_date`, `dim_customer`, `dim_product`, `dim_store`, `dim_channel`,
`fact_sales`, `fact_returns`. Also load `quality_summary` (a standalone table for the
data-quality panel).

For each file click **Transform Data** and check the column types:

| Columns | Type |
| --- | --- |
| all `*_key` columns, units, line_number, year, month_number, quarter | Whole number |
| every money column (`*_amount`, `unit_price`, `refund_amount`) | **Fixed decimal number** (the currency type, exact to the cent) |
| `calendar_date`, `first_order_date` | Date |
| `is_*`, `has_loyalty`, `eligible_90d`, `repeat_90d` | True/False |
| everything else | Text |

Power Query only connects and sets types. All business logic is already done in SQL, so there is
one source of truth.

## 2. Relationships (Model view)

All are **one-to-many, single direction** (the dimension filters the fact):

| From (one side) | To (many side) |
| --- | --- |
| dim_date[date_key] | fact_sales[date_key] |
| dim_date[date_key] | fact_returns[return_date_key] |
| dim_customer[customer_key] | fact_sales[customer_key] and fact_returns[customer_key] |
| dim_product[product_key] | fact_sales[product_key] and fact_returns[product_key] |
| dim_store[store_key] | fact_sales[store_key] and fact_returns[store_key] |
| dim_channel[channel_key] | fact_sales[channel_key] and fact_returns[channel_key] |

Don't relate `processing_store_key`, `original_sale_date_key` or the two facts to each other.
Then: select dim_date → **Mark as date table** → `calendar_date`. Hide all `*_key` columns in the
facts, so report users only see dimension fields.

Effect: one date slicer shows sales on their sale date and refunds on their return date; one store
slicer attributes refunds to the store where the item was **sold**.

## 3. Measures (create a table called `_Measures` and add these)

```DAX
Gross Sales = SUM ( fact_sales[gross_amount] )
Discounts = SUM ( fact_sales[discount_amount] )
Merchandise Sales = SUM ( fact_sales[net_sales_amount] )
Refunds = SUM ( fact_returns[refund_amount] )
Net Revenue = [Merchandise Sales] - [Refunds]
COGS = SUM ( fact_sales[cogs_amount] )
Gross Margin = [Merchandise Sales] - [COGS]
Gross Margin % = DIVIDE ( [Gross Margin], [Merchandise Sales] )
Orders = DISTINCTCOUNT ( fact_sales[order_id] )
Average Order Value = DIVIDE ( [Merchandise Sales], [Orders] )
Units Sold = SUM ( fact_sales[units] )
Returned Units = SUM ( fact_returns[returned_units] )
Refund Rate % = DIVIDE ( [Refunds], [Merchandise Sales] )

Identified Share % =
DIVIDE (
    CALCULATE ( [Merchandise Sales], dim_customer[is_identified] = TRUE () ),
    [Merchandise Sales]
)

Clients =
CALCULATE ( DISTINCTCOUNT ( fact_sales[customer_key] ), dim_customer[is_identified] = TRUE () )

Repeat Rate 90d =
DIVIDE (
    CALCULATE ( COUNTROWS ( dim_customer ), dim_customer[repeat_90d] = TRUE () ),
    CALCULATE ( COUNTROWS ( dim_customer ), dim_customer[eligible_90d] = TRUE () )
)

Top 10% Client Share =
VAR Buyers =
    FILTER (
        VALUES ( dim_customer[customer_key] ),
        dim_customer[customer_key] <> -1 && [Merchandise Sales] > 0
    )
VAR TopCount = ROUNDUP ( COUNTROWS ( Buyers ) * 0.1, 0 )
VAR TopBuyers = TOPN ( TopCount, Buyers, [Net Revenue], DESC )
RETURN
    DIVIDE ( SUMX ( TopBuyers, [Net Revenue] ), SUMX ( Buyers, [Net Revenue] ) )
```

Why these patterns: `DIVIDE` returns blank instead of an error when the denominator is 0;
`DISTINCTCOUNT` because orders have several lines; `CALCULATE` changes the filter context;
`SUMX` / `TOPN` iterate client by client. Format money measures as currency, 2 decimals.

## 4. Report pages

Put a footer text box on every page: *"Synthetic data. Sales dated by local sale date; refunds by
local return date and attributed to the original sale."*

**Page 1: Executive overview**
- Cards: Merchandise Sales, Refunds, Net Revenue, Gross Margin %, Orders, Average Order Value
- Line chart: Net Revenue by dim_date[year_month], legend dim_channel[channel_name]
- Slicers: dim_date[year_month] (or a date range), dim_store[store_name], dim_channel[channel_name]
- Text: data coverage (2025-01-01 to 2026-06-30)

**Page 2: Clients**
- Cards: Clients, Identified Share %, Top 10% Client Share, Repeat Rate 90d
- Clustered bar: Merchandise Sales ÷ Clients (average spend) by dim_customer[shopper_type]
- Bar: Repeat Rate 90d by shopper_type
- Note: "Repeat rate and top-10% share use all history; guests excluded."

**Page 3: Stores & products**
- Matrix: rows dim_product[category], columns dim_channel[channel_name], values Merchandise
  Sales and Refund Rate %
- Bar: Net Revenue by dim_store[store_name]
- Table: `quality_summary` (rows rejected or excluded, by file and reason)

## 5. Reconcile against SQL (the part Aaliyah will care about)

Open `exports/kpi_reference.csv`. For each row, set the same filter in Power BI and compare:

| Scope in the CSV | Power BI filter |
| --- | --- |
| All | none |
| Store: TOR01 / CAL01 / VAN01 / ONLINE | dim_store[store_code] |
| Channel: Online / In-store | dim_channel[channel_name] |
| Month: 2025-11 / 2025-12 / 2026-01 | dim_date[year_month] |
| Category: … | dim_product[category] |

Check merchandise_sales, refunds, net_revenue, orders and average_order_value. Money must match
**to the cent** and counts exactly. Fill in the table below, screenshot one matching pair for the
README, and keep this as evidence.

| Scope | Metric | SQL | Power BI | Match |
| --- | --- | --- | --- | --- |
| All | Net Revenue | | | |
| Month: 2026-01 | Refunds | | | |
| Store: VAN01 | Orders | | | |
| Category: Handbags | Average Order Value | | | |

If something doesn't match, check in this order: relationship direction or a missing
relationship; which date the measure uses; filters set on the visual or page; a money column left
as "Decimal number" instead of "Fixed decimal"; stale data (refresh).

Also compare in the same way: Top 10% Client Share (SQL ≈ 37.7%) and Repeat Rate 90d (SQL 51.1%),
from `sql/analysis/01_insights.sql`.

## 6. Before the trial ends (Jan 17)

- Save the `.pbix` into `powerbi/` and export a PDF of the three pages.
- Take screenshots of each page and of the reconciliation table.
- Record the demo walkthrough (see `docs/demo_guide.md`).
