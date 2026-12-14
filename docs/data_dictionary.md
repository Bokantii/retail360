# Data dictionary: analytics schema

Money: CAD, numeric(12,2). Dates: local business date. Instants: timestamptz (UTC).

## fact_sales (one row per accepted order / receipt line)

| Column | Meaning |
| --- | --- |
| sales_line_key | Surrogate primary key |
| sales_line_id | Natural key: `WEB-WO0001234#1` or `POS-TOR01-T2-000123#1` |
| order_id | Order ID unique across systems (count DISTINCT for orders) |
| line_number | Line within the order |
| source_system | WEB or POS |
| date_key | Local business date of the sale (YYYYMMDD) → dim_date |
| customer_key | → dim_customer; -1 = guest / unknown |
| product_key / store_key / channel_key | → dimensions |
| sold_at_utc | Instant of the sale |
| sale_local_date | Local business date |
| units | Quantity sold |
| unit_price | Price per unit at sale time |
| gross_amount | units × unit_price |
| discount_amount | Line discount |
| net_sales_amount | gross − discount (merchandise sales) |
| unit_cost / cogs_amount | Sale-time unit cost; units × unit_cost |
| raw_line_file / raw_line_row_id | Lineage back to the source row |

## fact_returns (one row per accepted return event)

| Column | Meaning |
| --- | --- |
| return_line_key | Surrogate primary key |
| return_line_id | Natural key `R000123#1` |
| original_sales_line_key | Audit link to fact_sales (not a Power BI relationship) |
| original_order_id | Order the item was bought on |
| return_date_key | Local business date of the return (processing location's zone) → dim_date |
| original_sale_date_key | Sale date, for cohort-style analysis |
| customer_key, product_key, store_key, channel_key | From the **original sale** |
| processing_store_key / processing_channel_key | Where the return was handled |
| returned_at_utc / return_local_date | Instant and local date of the return |
| returned_units | Units returned in this event |
| refund_amount | Merchandise refund for this event |

## dim_customer (one row per canonical customer, plus -1 Unknown)

| Column | Meaning |
| --- | --- |
| customer_key | Surrogate key; -1 = guest / unknown |
| canonical_customer_id | Cross-system customer ID (C000123) |
| city, province, segment | Latest values (SCD Type 1) |
| has_loyalty | Any linked record has a loyalty ID |
| source_systems | WEB, POS or POS+WEB |
| match_rule | How records were linked (LOYALTY_ID, EMAIL_EXACT, NO_MATCH, GUEST) |
| is_identified | false only for the Unknown member |
| first_order_date | First eligible order |
| eligible_90d / repeat_90d | 90-day repeat flags (see decisions §8) |
| shopper_type | Online only / In-store only / Online + in-store / No purchases / Guest |

No names or emails: they stay in staging.

## dim_product · dim_store · dim_channel · dim_date

| Table | Key | Main columns |
| --- | --- | --- |
| dim_product | product_key | sku, product_name, category, brand, current_unit_price |
| dim_store | store_key | store_code, store_name, city, province, iana_zone, is_online |
| dim_channel | channel_key | channel_code (ONLINE / IN_STORE), channel_name |
| dim_date | date_key (YYYYMMDD) | calendar_date, year, quarter, month_number, month_name, year_month, day_of_week, day_name, is_weekend |

## Staging tables worth knowing

| Object | Purpose |
| --- | --- |
| `<source>_checked` | Every raw row, typed, with outcome + reason_code |
| `stg_<source>` | Accepted rows only |
| `customer_identity_map` | Source customer → canonical customer, with match rule and conflict flag |
| `int_sales_unified` | Web + store accepted lines in one shape |
| `row_outcomes` / `rejected_records` / `quality_summary` | Reconciliation and data-quality report |
| `resolve_local_time()` | The timezone policy function |
| `audit.test_results` / `audit.kpi_reference` | Test results; independent KPI numbers for Power BI |
| `audit.order_value_stats` | Order-value descriptive statistics in SQL (checked against pandas) |

## Business-friendly views (analytics schema)

| View | One row per | Columns |
| --- | --- | --- |
| `v_monthly_performance` | month × channel | Month, Channel, Merchandise sales, Refunds, Net revenue, Orders, Average order value, Units sold |
| `v_store_performance` | store | Store, City, Merchandise sales, Refunds, Net revenue, Refund rate (%), Orders, Average order value |
| `v_client_segments` | shopper type | Shopper type, Clients, Average spend per client, Bought again within 90 days (%) |

## Python outputs (exports/)

| File | Content |
| --- | --- |
| `profile_report.md` | Raw-data profile (missing, distinct, max length, duplicates), order-value statistics, consistency summary |
| `python_sql_consistency.csv` | Every SQL vs pandas check with both values and PASS/FAIL |

## Reason codes

`EXACT_DUPLICATE`, `SUPERSEDED_VERSION`, `DUPLICATE_KEY`, `CONFLICTING_DUPLICATE`, `MISSING_TZ`,
`UNPARSEABLE_TIMESTAMP`, `NONEXISTENT_LOCAL_TIME`, `AMBIGUOUS_LOCAL_TIME`, `TZ_OFFSET_CONFLICT`,
`UNKNOWN_STORE`, `UNKNOWN_SKU`, `ORPHAN_LINE`, `PARENT_REJECTED`, `PARENT_EXCLUDED`,
`INVALID_QUANTITY`, `INVALID_PRICE`, `INVALID_DISCOUNT`, `EXCLUDED_STATUS`, `ORPHAN_RETURN`,
`RETURN_BEFORE_SALE`, `INVALID_REFUND`, `OVER_RETURN`, `REFUND_EXCEEDS_LINE`.
