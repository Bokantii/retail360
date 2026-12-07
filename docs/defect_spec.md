# Defect spec — web slice (v0)

Written before any cleaning code. The generator injects exactly these defects, and
`data/raw/_expected_outcomes.json` records which rows got each one. The cleaning code must
use generic rules (never the IDs in that file); the file is only used to check the result.

Seed: 42 · Data range: 2025-01-01 to 2026-06-30 (business dates, America/Toronto)

## Normal conditions (not defects, but the cleaning must handle them)

| Condition | Rate | Expected outcome |
| --- | --- | --- |
| Guest orders (blank `customer_id`) | 15% of orders | Keep. Counted in sales, mapped to the Unknown customer, excluded from customer metrics. |
| Cancelled orders | 3% of orders | Excluded from sales (`EXCLUDED_STATUS`), with their lines. |
| Pending orders | 2% of orders | Excluded from sales (`EXCLUDED_STATUS`), with their lines. |
| Timestamps in UTC (`...Z`) instead of a local offset | 10% of orders | Valid. Parse as an instant; same result as the offset format. |
| Shoppers in 3 time zones (Toronto, Edmonton, Vancouver offsets) | all orders | Valid. Business date is always taken in America/Toronto for web. |

## Injected defects

| ID | Defect | Table | Rate | Why it's realistic | Expected outcome |
| --- | --- | --- | --- | --- | --- |
| D1 | Exact duplicate customer rows | web_customers | 1% | Export retried | Collapse to one row (`DUPLICATE`) |
| D2 | Email with wrong casing / extra spaces | web_customers | 5% | Manual entry, different systems | Normalize (trim + lowercase), keep |
| D3 | Category with wrong casing / trailing spaces | products | 5% | Manual catalogue maintenance | Normalize, keep |
| D4 | Timestamp with no offset or zone | web_orders | 0.5% | System exported local time without zone | Reject order (`MISSING_TZ`); its lines → `PARENT_REJECTED` |
| D5 | Exact duplicate order-line rows | web_order_items | 1% | Export retried | Collapse to one row (`DUPLICATE`) |
| D6 | Line points to an order that doesn't exist | web_order_items | 0.3% | Broken reference between systems | Reject (`ORPHAN_LINE`) |
| D7 | SKU not in the product catalogue | web_order_items | 0.3% | Retired or mistyped SKU | Reject (`UNKNOWN_SKU`) |
| D8 | Quantity zero or negative | web_order_items | 0.2% | Data-entry or integration error | Reject (`INVALID_QUANTITY`) |
| D9 | Discount larger than the line value | web_order_items | 0.5% | Price override error | Reject (`INVALID_DISCOUNT`) |

Line-level defects (D5–D9) are only injected on lines of completed orders with a valid
timestamp, so each line has exactly one expected outcome.

## Reconciliation the cleaning must pass

For every file: raw rows = accepted + duplicates + rejected + excluded.
