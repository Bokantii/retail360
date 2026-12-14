# Demo guide: the most convincing 10 minutes

## What the demo must prove

Aaliyah said she cares about cleaning, data modeling, timestamps and time zones, analytics, and
explaining decisions. In 10 minutes, leave her sure of three things:

1. **You handle messy data rigorously.** Nothing silently fixed or dropped; everything reconciles.
2. **You model and handle time correctly.** Grain, keys, local business dates, DST.
3. **The numbers can be trusted, and you understand them.** Tests, SQL = Power BI to the cent,
   and you can change things live.

Point 3 is what turns a nice project into a convincing one.

## The format

| Asset | Length | When |
| --- | --- | --- |
| Recorded walkthrough (screen + voice) | 6–8 min | Record by **Jan 17**, while Power BI still runs |
| GitHub repo + README | — | Sent with the video |
| Live call (if she agrees) | 20–30 min | 10 min demo, rest questions and a live change |

After Jan 17 the Parallels trial ends, so in the live call: run SQL live in pgAdmin, show Power BI
as the exported PDF and screenshots, and keep the recorded video as backup if anything breaks.

## Setup checklist (30 minutes before)

- [ ] Fresh run: `./run_pipeline.sh` ends with "all tests passed"
- [ ] pgAdmin open on `retail_customer360` with `sql/analysis/02_demo_queries.sql` loaded
- [ ] Terminal open in `~/retail360`, font size large
- [ ] Power BI (or the PDF of the 3 pages) open
- [ ] Architecture and star-schema diagrams open (`docs/` or slides)
- [ ] `exports/kpi_reference.csv` open next to the Power BI screenshot that matches it
- [ ] Notifications off, other windows closed

## The script (10 minutes)

**0:00 Opening (30 s)**
> "Thanks for the challenge you gave me at BFUTR. I built an end-to-end Customer360 for a fictional
> Canadian luxury retailer: web and store sales, three time zones, messy on purpose. I'll show how
> the data is cleaned, how it's modeled, how time is handled, how I prove the numbers, and three
> findings."

**0:30 Architecture (1 min)**: show the diagram.
> "Raw keeps files exactly as received. Staging cleans and validates, and every raw row gets exactly
> one outcome and a reason. Analytics is a star schema. In Fabric terms that's bronze, silver, gold,
> with the star schema as the semantic model."

**1:30 One command, SQL and Python checks (1 min)**: run `./run_pipeline.sh` live, or show the last run.
> "One command rebuilds everything from the raw files. 67 SQL tests check the cleaning and the model;
> then Python profiles the data and recalculates every KPI independently, 177 checks that must match
> SQL to the cent. If anything fails, it stops. Rerunning gives identical keys and totals."

**2:30 Messy data (1.5 min)**: open `exports/profile_report.md` (the raw profile), then demo queries 1 and 2.
> "Before cleaning, I profile every file in Python: missing values, distinct counts, lengths, duplicates."
> "Every file reconciles: raw rows equal accepted plus duplicates plus rejected plus excluded. Here's
> one defect: a web order with no time zone. I can't know the real instant, so I reject it with a
> reason instead of guessing. Formatting problems with one obvious answer, like case and spaces,
> are fixed and recorded."

**4:00 Time zones (2 min)**: demo queries 3 and 4.
> "Every event is stored in UTC, but reported on the local business day. 2,075 sale lines fall on a
> different day in UTC. A 9 pm sale in Vancouver is tomorrow in UTC, so using the UTC date would
> misstate daily sales. These are DST cases: 2:30 am on spring-forward day doesn't exist, so it's
> rejected; 1:30 am on fall-back day happens twice, so without an offset it's rejected, and with an
> offset the offset decides."

**6:00 The model (1.5 min)**: star diagram, then demo query 6.
> "Sales are one row per order line, the lowest grain. Returns are their own fact, because a line can
> come back in several events on other days and at another store. Joining the two facts naively
> overstates sales by about $40,000. That's fan-out, and this is how I avoid it."

**7:30 Proving the numbers (1 min)**: kpi_reference next to Power BI, then demo query 7.
> "I calculate every KPI independently in SQL and check Power BI against it to the cent, for
> several filters. And any number traces back to the exact raw rows behind it."

**8:30 Three findings (1.5 min)**: Power BI pages 2 and 3. Always say "in this synthetic data".
1. **Online refunds are about 3× in-store; online shoes are the highest at 10%.**
   *So what:* with real data, I'd look at online sizing and fit information for shoes first.
2. **The top 10% of clients drive about 38% of client revenue.**
   *So what:* clienteling time should be concentrated there; losing a few of them is material.
3. **Clients who shop online and in store spend about 1.9× more and come back within 90 days far
   more often (76% vs 43–50%).**
   *So what:* that's correlation, not proof. I'd test it, for example by inviting online clients to
   in-store appointments and measuring the difference.

**10:00 Close (30 s)**
> "Limitations: it's synthetic, Type 1 history, and no incremental loads. Next would be dbt, SCD Type 2
> and row-level security. Everything is validated by the answer key, the tests and the
> reconciliation. If you'd like, ask me to change something and I'll show you the effect live. And I'd really value your feedback on what you'd do differently."

## The move that convinces: a live change

Offer it, and have two rehearsed:
- **Reporting convention:** change the web business-date zone to Vancouver, rerun, and show how
  December's numbers move. That proves you understand that conventions change numbers.
- **Matching rule:** switch off email matching, rerun, and show the pipeline stop on
  `canonical_customers` 640 → 680, then explain why the test caught it.

Practise both until each takes under 2 minutes, including the rerun.

## Numbers to know by heart

(Valid if your `data/raw/_manifest.json` checksums match the ones in the README, i.e. same seed and
pinned library versions. Otherwise use your own `exports/kpi_reference.csv`.)

| Fact | Value |
| --- | --- |
| Tests | 67 SQL tests + 177 SQL/Python consistency checks, all passing |
| Typical order (median / mean) | $489.98 / $685.75: long tail of big orders |
| Raw rows / accepted sale lines | 12,979 raw rows across 9 files · 6,763 sale lines in fact_sales |
| Canonical customers | 640 (from 800 records: 120 loyalty matches, 40 email matches, 5 conflicts kept apart) |
| Merchandise sales / refunds / net revenue | $2,956,278.55 / $166,352.64 / $2,789,925.91 |
| Orders / AOV (average order value) | 4,311 / $685.75 |
| Lines on a different day in UTC | 2,075 |
| Fan-out overstatement | ~$40,000 |
| Refund rate online vs in-store | ~8–10% vs ~2–4% |
| Top 10% client share | 37.7% |
| 90-day repeat rate | 51.1% (522 eligible first-time buyers) |
| Identified share of revenue | 74% |

## Questions to expect (answers in your Anki deck 15 and `docs/decisions.md`)

- "Your data is synthetic. Why should I trust the insights?"
- "Why reject the DST rows instead of picking one?"
- "Why not match customers on name?"
- "Why is fact_sales at line grain?"
- "How would this run in Fabric, at Holt Renfrew's scale?" Mention incremental loads, a
  lakehouse (bronze/silver/gold), dbt or notebooks, the semantic model, row-level security.
- "What would you do differently?" Have a real answer from your study drills.
- "What was the hardest bug?" The one-cent SQL vs Python mismatch: four percentiles differed by a
  cent because Python's `round()` rounds half to even and PostgreSQL rounds half up. Found by the
  consistency check, fixed with exact decimals and half-up rounding. Lesson: never compare money
  as floats, and know each tool's rounding rule.
- "Why PostgreSQL and not MySQL? Why not dbt? Warehouse or lake?" See `docs/decisions.md` §12–13.
- "What did you mean by character counts?" If she raises it: profiling shows the maximum length of
  every column, and the tests check identifier lengths with `char_length()` (`LEN` in DAX).

## Mistakes to avoid

- Reading from a script, or showing code line by line. Show results; open code only when asked.
- Calling findings facts about a real retailer.
- Going over 10 minutes before questions.
- Debugging live. If something breaks, switch to the recording and move on.

## Rehearsal plan

1. Jan 18: first full run-through, timed, recorded for yourself.
2. Jan 19: second run with a friend interrupting with questions from Anki deck 15.
3. Jan 20: both live changes, timed.
4. Jan 21: final recording (if Power BI is gone, use the Jan 17 screen captures).
5. Send to Aaliyah: repo link + video + one line asking whether she'd be open to reviewing it.

## Message to send with it (adapt)

> Hi Aaliyah, following up on your BFUTR challenge: I've finished the end-to-end Customer360 project.
> It covers cleaning with full reconciliation, a star schema, UTC and local business dates including
> DST cases, and Power BI checked against independent SQL. Here's a 7-minute walkthrough [link] and
> the repo [link]. Would you be open to reviewing it? I'd really value your feedback on what you'd
> do differently.
