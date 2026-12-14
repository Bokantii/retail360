# Defect spec (generator v1)

Written before the cleaning code. The generator injects exactly these problems, and
`data/raw/_expected_outcomes.json` records which rows got each one (the answer key).
The cleaning code uses generic rules and never the IDs in that file; the file is only used by the
tests to check the result.

Seed: 42 · Data range: 2025-01-01 to 2026-06-30 · Fictional Canadian luxury retailer:
online store + Toronto, Calgary and Vancouver stores.

## Normal conditions (not errors, but the cleaning must handle them)

| Condition | Where | Expected treatment |
| --- | --- | --- |
| Guest purchases (no customer ID) | ~15% of web orders, ~35% of store receipts | Kept in sales; mapped to the Unknown customer; excluded from customer metrics |
| Cancelled / pending web orders, voided receipts, cancelled returns | ~3% / 2% / 2% / ~1.5% | `EXCLUDED_STATUS`; their lines `PARENT_EXCLUDED` |
| Web timestamps in UTC (`...Z`) instead of a local offset | ~10% of web orders | Valid instant, same result as the offset form |
| Shoppers in 3 time zones | all web orders | Valid; web business date always taken in America/Toronto |
| Store terminals that send an offset with local time | ~30% of receipts | Offset is used only if it agrees with the store's zone |
| Receipt numbers repeat across stores/terminals | all receipts | Key is store + terminal + receipt number |
| Same person in web and store systems | 120 share a loyalty ID, 40 share only an email | Merged into one canonical customer |
| Split returns (1 unit now, the rest later) | ~40% of multi-unit returns | Accepted while running total ≤ units sold |

## Injected defects

| ID | Defect | File | Count | Why it's realistic | Expected outcome |
| --- | --- | --- | --- | --- | --- |
| D1 | Exact duplicate customer rows | web_customers | 5 | Export retried | `DUPLICATE` (collapsed) |
| D2 | Email with wrong case / spaces | web_customers | 25 | Manual entry | Normalized, kept |
| D3 | Category with wrong case / spaces | products | 5 | Manual catalogue edits | Normalized, kept |
| D4 | Timestamp with no offset or zone | web_orders | 10 | Local time exported without zone | `MISSING_TZ`; lines `PARENT_REJECTED` |
| D5 | Exact duplicate order lines | web_order_items | 31 | Export retried | `DUPLICATE` |
| D6 | Line points to an order that doesn't exist | web_order_items | 9 | Broken reference | `ORPHAN_LINE` |
| D7 | SKU not in the catalogue | web_order_items | 9 | Retired / mistyped SKU | `UNKNOWN_SKU` |
| D8 | Quantity 0 or negative | web_order_items | 6 | Integration error | `INVALID_QUANTITY` |
| D9 | Discount larger than the line value | web_order_items | 15 | Price override error | `INVALID_DISCOUNT` |
| P1 | Store code wrong case / trailing space (`tor01 `) | pos_receipts | 50 | Terminal configuration | Normalized, kept |
| P2 | Store code not in the store list (`MTL01`) | pos_receipts | 3 | New store not set up | `UNKNOWN_STORE`; lines `PARENT_REJECTED` |
| P3 | Local time that doesn't exist (spring-forward gap) | pos_receipts | 2 | Terminal clock / batch error* | `NONEXISTENT_LOCAL_TIME` |
| P4 | Local time that happens twice (fall-back overlap), no offset | pos_receipts | 2 | Terminal clock / batch error* | `AMBIGUOUS_LOCAL_TIME` |
| P5 | Overlap time **with** an offset | pos_receipts | 2 | Terminal sends offset | Accepted: offset picks the instant |
| P6 | Offset that disagrees with the store's zone | pos_receipts | 1 | Misconfigured terminal | `TZ_OFFSET_CONFLICT` |
| P7 | Exact duplicate receipt lines | pos_receipt_items | 30 | Export retried | `DUPLICATE` |
| P8 | Discount larger than the line value | pos_receipt_items | 12 | Price override error | `INVALID_DISCOUNT` |
| I1 | Same email, two different loyalty IDs | web + pos customers | 5 pairs | Shared family email | Not merged; flagged for review |
| R1 | Return of an order that doesn't exist | returns | 3 | Broken reference | `ORPHAN_RETURN` |
| R2 | Extra unit returned on a fully returned line | returns | 3 | Double processing | `OVER_RETURN` |
| R3 | Refund larger than the line was worth | returns | 3 | Keying error | `INVALID_REFUND` |
| R4 | Return dated before the sale | returns | 2 | Clock / keying error | `RETURN_BEFORE_SALE` |

\* Stores are closed at 01:00–03:00. These rows deliberately simulate clock or batch-upload errors
so the timezone policy is proven on real gap and overlap times (2025-03-09, 2025-11-02, 2026-03-08).

Each row gets at most one defect, so every row has exactly one expected outcome.

## Reconciliation the pipeline must pass

For every file: raw rows = accepted + duplicate + rejected + excluded. The tests in
`sql/tests/01_run_tests.sql` check every count above against the answer key.
