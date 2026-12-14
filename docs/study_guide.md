# Study guide: own every line before the demo

The goal: you can explain any file and make a change live while Aaliyah watches.
Study in pipeline order. For each step: **read** the file, **run** it, **explain** it out loud in
2 minutes without notes, then do the **drill**. Tick it off only when the drill works.

Course sections refer to your PostgreSQL course. Anki subdecks are `Retail360::…`.

## Schedule

| Dates | Focus | Course sections | Anki |
| --- | --- | --- | --- |
| Dec 10–14 | Run it on the Mac; raw layer; reading results in pgAdmin | 3, 4, 5, 6 | 03 SQL, 09 Pipeline |
| Dec 15–20 | Customers, web and store sales staging; identity matching | 14, 15, 17, 18 | 06 Cleaning, 07 Identity |
| Dec 21–27 (light) | Timezone policy and returns | 16, 25, 26 | 08 Time Zones |
| Dec 28–Jan 3 (light) | Star schema, tests, KPI reference | 3, 8, 12, 28 (ROW_NUMBER, SUM OVER, NTILE) | 04, 05, 12 |
| Jan 4–17 | Build Power BI (Parallels trial) and reconcile | Microsoft Learn: DAX basics | 10 Power BI, 11 KPIs |
| Jan 18–24 | Rehearse the demo; record it; send it | — | 15 Tough Questions, 16 Tools & Concepts |

## Step by step

### 1. Run everything (`run_pipeline.sh`)
- Explain: what each layer is for; why one command rebuilds everything; why it's safe to rerun.
- Drill: run `./run_pipeline.sh`, then `SKIP_GENERATE=1 ./run_pipeline.sh`. Open
  `exports/kpi_reference.csv` after each run. Same numbers? Why?

### 2. The generator (`python/generate_data.py`, `docs/defect_spec.md`)
- Explain: the seed, the long-tail spend, seasonality, why defects were written down first,
  what `_expected_outcomes.json` is for.
- Drill: change `SEED = 42` to `SEED = 7`, rerun. Counts change, but the tests still pass. Why?
  (Answer: the tests read the answer key from the same run.) Change it back.

### 3. Raw (`sql/raw/01_load_raw.sql`)
- Explain: why every column is text; what `ingest_row_id` is for; what `\copy` does.
- Drill: in pgAdmin, find the raw row behind any rejected record:
  `SELECT * FROM staging.rejected_records LIMIT 5;` then look up its `ingest_row_id` in the raw table.

### 4. Reference data and customers (`sql/staging/02_reference.sql`, `03_customers.sql`)
- Explain: the `_checked` table / `stg_` view pattern; `trim`, `lower`, `initcap`;
  `row_number() OVER (PARTITION BY …)` for duplicates; EXACT_DUPLICATE vs SUPERSEDED_VERSION.
- Drill: write a query counting how many emails were fixed (`email_was_fixed`) in each system.

### 5. Identity (`sql/staging/04_customer_identity.sql`)
- Explain: the four rules; why never names; why a false merge is worse than a missed one;
  what the conflict flag means.
- Drill: comment out the two `EMAIL_EXACT` lines (rule 3, in both CASE expressions) and rerun with
  `SKIP_GENERATE=1`. The pipeline stops: `canonical_customers` goes from 640 to 680. Explain what
  happened, then restore the lines.

### 6. Web and store sales (`05_web_sales.sql`, `06_pos_sales.sql`, `07_sales_unified.sql`)
- Explain: order of checks = precedence; why lines inherit their parent's outcome; why the store
  key is store + terminal + receipt; `UNION ALL` vs `UNION`; the global order ID.
- Drill: in `06_pos_sales.sql`, comment out `WHEN tz_reason IS NOT NULL THEN tz_reason` and rerun.
  Which tests fail, and why is that good? Restore it.

### 7. Time zones (`01_timezone_policy.sql`)
- Explain: instant vs wall time; offset vs IANA zone; gap and overlap; how the round-trip check
  finds a gap and the ±1 hour check finds an overlap; why Calgary is America/Edmonton.
- Drill: run these and predict each answer before you look:
  ```sql
  SELECT * FROM staging.resolve_local_time('2025-03-09 02:30:00', 'America/Toronto', NULL);
  SELECT * FROM staging.resolve_local_time('2025-11-02 01:30:00', 'America/Toronto', '-04:00');
  SELECT * FROM staging.resolve_local_time('2025-12-14 21:30:00', 'America/Vancouver', NULL);
  ```
- Drill 2: change the web reporting zone from `America/Toronto` to `America/Vancouver` in
  `05_web_sales.sql` (two places), rerun, and compare `Month: 2025-12` in `kpi_reference.csv`.
  Explain why a reporting convention changes the numbers. Restore it.

### 8. Returns (`08_returns.sql`)
- Explain: why returns are events; the running total with `SUM() OVER (ORDER BY …)`; why the
  running total only counts events that passed the other checks; return date vs original sale.
- Drill: write a query listing sale lines with more than one return event.

### 9. Reconciliation (`09_row_outcomes.sql`)
- Explain: raw = accepted + duplicate + rejected + excluded, for every file.
- Drill: run demo query 1 in `sql/analysis/02_demo_queries.sql` and check one row by hand.

### 10. Star schema (`sql/analytics/*.sql`)
- Explain: grain of each fact; surrogate vs business keys; the -1 Unknown customer; the Online
  store; why there are no names in dim_customer; SCD Type 1; why repeat flags are computed in SQL.
- Drill: write the fan-out query yourself (join both facts on order ID and sum sales), then the
  correct version. Compare with demo query 6.

### 11. Tests and KPI reference (`sql/tests/*.sql`)
- Explain: where expected values come from; the test groups; why the pipeline stops on failure;
  how `kpi_reference` is used to check Power BI.
- Drill: add one test of your own, e.g. "no fact_sales row has units <= 0" (observed count, expected 0).

### 12. Python profiling and SQL/Python consistency (`python/profile_and_reconcile.py`)
- Explain: why profile before cleaning; the three groups of checks (raw cleaning counts, KPIs,
  order-value statistics); why money is compared as `Decimal`, never float; the one-cent rounding
  bug (Python `round()` = half to even, PostgreSQL = half up) and how it was fixed.
- Drill: open `exports/profile_report.md`. Which raw column has the most missing values, and why is
  that expected? Then change `ROUND_HALF_UP` to `ROUND_HALF_EVEN` in `cents()`, run
  `python python/profile_and_reconcile.py`, watch the check fail, and restore it.

### 13. Insights (`sql/analysis/01_insights.sql`, `sql/analytics/04_reporting_views.sql`)
- Explain each query in one sentence, the business "so what", and the synthetic caveat.
- Drill: change Q3 to the top 20% of clients (`ntile(5)`). What share do you get?
- Drill: query `analytics.v_store_performance` and explain each column to a non-technical manager.

### 14. Concepts to know (no code): `docs/decisions.md` §12–13
- Explain: PostgreSQL vs MySQL, what dbt would add, warehouse vs lake vs lakehouse, and why each
  tool was chosen.

## Ready check

- [ ] I can draw the architecture and the star schema from memory.
- [ ] I can explain every reason code.
- [ ] I can run all drills without looking at this guide.
- [ ] I can make one change live (reporting zone or identity rule) and explain the effect.
- [ ] Power BI matches SQL to the cent for the reference scopes.
