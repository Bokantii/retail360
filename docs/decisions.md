# Design decisions

Each decision: what I chose, why, and what I gave up.

## 1. Layers: raw → staging → analytics

- **raw** keeps every file exactly as received, every column as text, plus `ingest_row_id`
  (row order in the file) and `source_file`. Nothing is fixed here, so any result can be traced
  back to the original line.
- **staging** types, cleans and validates. Each source has a `<name>_checked` table holding
  **every** raw row with an `outcome` (ACCEPTED / DUPLICATE / REJECTED / EXCLUDED) and a
  `reason_code`. The `stg_` views keep only accepted rows.
- **analytics** is the star schema used for reporting.

Why: reconciliation becomes a simple count (`raw rows = accepted + duplicate + rejected +
excluded`), and nothing disappears without a reason. Fabric equivalent: bronze / silver / gold.

## 2. Reject, don't silently fix

Bad values are rejected with a reason code instead of being "corrected" by guesswork. Formatting
problems that have one obvious answer (case, spaces) are normalized and kept, and a
`*_was_fixed` column records it. A missing value is never replaced by zero.

## 3. Grain

- `fact_sales`: **one row per accepted order line** (web) or receipt line (store). Lowest level that
  keeps product, quantity, price and discount; it can roll up to order, day, store or category.
- `fact_returns`: **one row per return event**. A line can be returned in several events, on its
  own date, at a different location, so returns can't be a column on sales.
- Orders are counted as `DISTINCT order_id`, never by counting lines.

## 4. Keys

- Surrogate integer keys in the warehouse, assigned in a fixed order so reruns produce the same keys.
- Business keys kept alongside (`sku`, `store_code`, `canonical_customer_id`, `sales_line_id`).
- Order IDs are made unique across systems: `WEB-WO0001234`, `POS-TOR01-T2-000123`.
  A store receipt number is only unique within store + terminal.
- Unknown member `customer_key = -1` for guests, so fact rows never have NULL foreign keys.
- Virtual store `ONLINE`, so every sale has a store.

## 5. Time zones

- Every event is stored as an instant (`timestamptz`, UTC). Reports use the **local business date**:
  the store's own zone for in-store events, `America/Toronto` for online (company convention).
  A 21:30 sale in Vancouver is the next day in UTC; it still counts on the local day.
- Named IANA zones, never fixed offsets: `America/Toronto`, `America/Edmonton` (Calgary),
  `America/Vancouver`. Fixed offsets break twice a year at DST.
- One function, `staging.resolve_local_time`, applies the policy everywhere:
  - Offset supplied → used only if it agrees with the zone (`TZ_OFFSET_CONFLICT` otherwise).
  - Wall time inside the spring-forward gap → `NONEXISTENT_LOCAL_TIME`.
  - Wall time inside the fall-back overlap with no offset → `AMBIGUOUS_LOCAL_TIME`
    (with an offset, the offset picks which of the two instants).
  - Web orders with no offset at all → `MISSING_TZ` (we don't know where the shopper was).
- Raw timestamp text is kept for lineage.

Gave up: a handful of events are excluded instead of guessed. That's the safer error for finance.

## 6. Customer identity

Rules, in order: (1) same loyalty ID; (2) no loyalty ID, but the email belongs to exactly one
loyalty member; (3) exact normalized email used by at most one record per system;
(4) otherwise unmatched. Never on names.

A false merge (two people combined) is worse than a missed match for a luxury retailer: it corrupts
a client's history and could expose one client's purchases to another's advisor. So an email
attached to two different loyalty IDs is **not** merged and is flagged for review.

Guests stay in sales totals but are excluded from customer metrics; reports show identified
coverage (74%) next to customer metrics.

## 7. Returns

- Must link to exactly one accepted sale line (`ORPHAN_RETURN` otherwise).
- Can't happen before the sale; one event can't refund more than the line's value.
- Running total in time order: units returned can never exceed units sold (`OVER_RETURN`).
- Refunds are reported on the **return date**, attributed to the **original sale's** store,
  channel, product and customer. The processing store is kept separately.

## 8. KPI definitions

| KPI | Definition |
| --- | --- |
| Gross sales | Σ quantity × unit price |
| Discounts | Σ line discounts |
| Merchandise sales | gross sales − discounts |
| Refunds | Σ accepted refund amounts, by return date |
| Net revenue | merchandise sales − refunds |
| COGS | Σ quantity × sale-time unit cost |
| Gross margin | merchandise sales − COGS (simple version; no cost recovery on returns) |
| Orders | distinct order IDs with at least one accepted line |
| AOV | merchandise sales ÷ orders |
| 90-day repeat rate | identified first-time buyers with a 2nd order within 90 days ÷ those with a full 90 days of data after their first order |

Excluded everywhere: tax, shipping, cancelled/pending orders, voided receipts, cancelled returns.

## 9. Slowly changing dimensions

Type 1 (overwrite) for the MVP: a customer's past sales show their **current** segment. Type 2
(keep history) is a documented next step.

## 10. Governance

No names or emails in the analytics schema (a test enforces it). Credentials live in `.env`
(ignored by git). Data is clearly labelled synthetic. The data-quality summary is part of the report.

## 11. SQL and Python: who does what, and how they stay consistent

- **SQL (PostgreSQL)** does the cleaning, modeling and KPI calculations: set-based work close to
  the data, easy to test and to rerun.
- **Python (pandas)** generates the synthetic data, **profiles** the raw files (missing values,
  distinct counts, character lengths, duplicates), produces **descriptive statistics**, and
  **independently recalculates** key numbers to check SQL: cleaning counts from the raw CSVs, every
  KPI from the exported star schema, and order-value statistics. 177 checks, exact to the cent.
- The check earned its place on its first run: four percentiles differed by one cent because
  Python's `round()` rounds half to even (200.745 → 200.74) while PostgreSQL rounds half up
  (→ 200.75). Fix: exact `Decimal` arithmetic with `ROUND_HALF_UP` in Python, so both agree.
  Lesson: never compare money as floats, and know each tool's rounding rule.

## 12. Tool choices

| Need | Chosen | Why | Alternatives considered |
| --- | --- | --- | --- |
| Database | PostgreSQL | Free, standard SQL, strong `timestamptz` and time-zone support, window functions, constraints | MySQL (also relational SQL; weaker time-zone handling and fewer analytic features); SQL Server |
| Transformations | Plain SQL files run in order | Every line is visible and explainable; no extra framework to learn first | dbt (adds modular models, tests and docs; the natural next step, since the layers map directly to dbt models) |
| Data generation, profiling, consistency checks | Python + pandas | Flexible for generating and profiling files; a second, independent way to calculate the numbers | SQL only (no independent check) |
| Reporting | Power BI | What the target team uses; strong semantic model and DAX | Tableau (runs on Mac; less aligned with a Microsoft/Fabric shop) |
| Version control | Git + GitHub | Reviewable, reproducible history | — |
| Platform | Local Postgres | Zero cost; enough for 13k rows | Microsoft Fabric (lakehouse + Power BI in one place; right at company scale, overkill for a portfolio MVP) |

## 13. Data warehouse vs data lake (vs lakehouse)

- **Data warehouse:** structured, cleaned, modeled data (tables with schemas), optimized for SQL
  analytics and reporting. Schema defined *before* loading (schema-on-write). Retail360's analytics
  layer is a small warehouse: a star schema.
- **Data lake:** cheap storage of raw files in any format (CSV, JSON, images, logs), schema applied
  only when read (schema-on-read). Great for keeping everything and for data science; risky as a
  "data swamp" without governance.
- **Lakehouse** (e.g. Microsoft Fabric): files in a lake with warehouse features on top (tables,
  transactions, SQL), organized as bronze → silver → gold. Retail360 mirrors that: raw = bronze,
  staging = silver, analytics = gold.
