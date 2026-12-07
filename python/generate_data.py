"""
Retail360 synthetic data generator — web slice (v0).

Creates fictional data for a Canadian luxury retailer and injects the defects listed
in docs/defect_spec.md. Same seed -> same files, every time.

Run from the repo root:  python python/generate_data.py
Outputs: data/raw/*.csv, data/raw/_manifest.json, data/raw/_expected_outcomes.json
"""

import hashlib
import json
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from zoneinfo import ZoneInfo

import numpy as np
import pandas as pd
from faker import Faker

# ---------------------------------------------------------------- settings
SEED = 42
GENERATOR_VERSION = "0.1.0"
START, END = date(2025, 1, 1), date(2026, 6, 30)   # 18 months: one holiday season, 3 DST changes
N_CUSTOMERS = 500
N_PRODUCTS = 100
N_ORDERS = 2000
OUT = Path("data/raw")

rng = np.random.default_rng(SEED)   # all randomness comes from here...
Faker.seed(SEED)                    # ...and from a seeded Faker (names only)
fake = Faker("en_CA")
UTC = timezone.utc

# ---------------------------------------------------------------- reference data
STORES = [
    ("TOR01", "Toronto Flagship", "Toronto", "ON", "America/Toronto"),
    ("CAL01", "Calgary", "Calgary", "AB", "America/Edmonton"),
    ("VAN01", "Vancouver", "Vancouver", "BC", "America/Vancouver"),
    ("ONLINE", "Online Store", None, None, "America/Toronto"),
]
# where web shoppers live: city, province, zone, share
CITIES = [("Toronto", "ON", "America/Toronto", 0.5),
          ("Calgary", "AB", "America/Edmonton", 0.2),
          ("Vancouver", "BC", "America/Vancouver", 0.3)]
# category: (median price CAD, share of products)
CATEGORIES = {"Womenswear": (450, 0.25), "Menswear": (380, 0.20), "Shoes": (520, 0.15),
              "Handbags": (1400, 0.12), "Beauty": (95, 0.18), "Accessories": (260, 0.10)}
ITEMS = {"Womenswear": ["Silk Blouse", "Wrap Dress", "Wool Coat", "Pleated Skirt", "Cashmere Sweater"],
         "Menswear": ["Oxford Shirt", "Wool Blazer", "Chinos", "Merino Sweater", "Overcoat"],
         "Shoes": ["Leather Loafer", "Ankle Boot", "Sneaker", "Pump", "Derby Shoe"],
         "Handbags": ["Tote", "Crossbody Bag", "Clutch", "Shoulder Bag", "Top-Handle Bag"],
         "Beauty": ["Eau de Parfum", "Face Serum", "Lipstick", "Night Cream", "Cleanser"],
         "Accessories": ["Silk Scarf", "Leather Belt", "Sunglasses", "Wallet", "Cashmere Gloves"]}
BRANDS = ["Maison Arlo", "Vela", "Northlight", "Corvin & Co", "Elsewhere", "Atelier Nove",
          "Strand", "Lumen", "Halden", "Ostra"]


def pick(options, weights, size=None):
    """Weighted random choice that always uses our seeded rng."""
    w = np.array(weights, dtype=float)
    return rng.choice(options, size=size, p=w / w.sum())


# ---------------------------------------------------------------- 1. stores
stores = pd.DataFrame(STORES, columns=["store_code", "store_name", "city", "province", "iana_zone"])

# ---------------------------------------------------------------- 2. products
cats = pick(list(CATEGORIES), [v[1] for v in CATEGORIES.values()], size=N_PRODUCTS)
products = pd.DataFrame({
    "sku": [f"SKU-{i:05d}" for i in range(1, N_PRODUCTS + 1)],
    "product_name": [pick(ITEMS[c], [1] * len(ITEMS[c])) for c in cats],
    "category": cats,
    "brand": pick(BRANDS, [1] * len(BRANDS), size=N_PRODUCTS),
})
# price: lognormal around the category median -> a few very expensive items
products["unit_price"] = [round(CATEGORIES[c][0] * rng.lognormal(0, 0.35), -1) - 0.01 for c in cats]
products["unit_cost"] = (products["unit_price"] * rng.uniform(0.35, 0.55, N_PRODUCTS)).round(2)

# ---------------------------------------------------------------- 3. web customers
city_idx = pick(range(len(CITIES)), [c[3] for c in CITIES], size=N_CUSTOMERS)
firsts = [fake.first_name() for _ in range(N_CUSTOMERS)]
lasts = [fake.last_name() for _ in range(N_CUSTOMERS)]
# spend propensity: long tail (few big spenders). Drives both order frequency and segment.
propensity = rng.lognormal(0, 1.1, N_CUSTOMERS)
rank = pd.Series(propensity).rank(pct=True)
segment = np.where(rank > 0.95, "Platinum", np.where(rank > 0.80, "Gold", "Standard"))
has_loyalty = rng.random(N_CUSTOMERS) < 0.60
loyalty_numbers = rng.choice(np.arange(1_000_000, 9_999_999), size=N_CUSTOMERS, replace=False)

customers = pd.DataFrame({
    "web_customer_id": [f"W{i:06d}" for i in range(1, N_CUSTOMERS + 1)],
    "loyalty_id": [f"L{n}" if h else "" for n, h in zip(loyalty_numbers, has_loyalty)],
    "first_name": firsts,
    "last_name": lasts,
    "email": [f"{f}.{l}{i}@example.com".lower().replace(" ", "").replace("'", "")
              for i, (f, l) in enumerate(zip(firsts, lasts), start=1)],
    "city": [CITIES[i][0] for i in city_idx],
    "province": [CITIES[i][1] for i in city_idx],
    "segment": segment,
    "source_updated_at": [
        (datetime(2024, 6, 1, tzinfo=UTC) + timedelta(seconds=int(s))).strftime("%Y-%m-%dT%H:%M:%SZ")
        for s in rng.integers(0, 200 * 86400, N_CUSTOMERS)],
})
customer_zone = {cid: CITIES[i][2] for cid, i in zip(customers["web_customer_id"], city_idx)}

# ---------------------------------------------------------------- 4. web orders
days = pd.date_range(START, END, freq="D")


def day_weight(d):
    """Seasonality: holiday peak, Black Friday, Boxing Day, quiet Jan-Feb, busier weekends."""
    w = 1.0
    if d.weekday() >= 5:
        w *= 1.2
    if d.month in (1, 2):
        w *= 0.7
    if d.month == 11 and d.day >= 15:
        w *= 1.8
    if d.month == 12 and d.day <= 24:
        w *= 2.2
    if (d.month, d.day) == (12, 26):
        w *= 4.0                                   # Boxing Day
    if d.month == 12 and d.day >= 27:
        w *= 1.5
    if d.date() == date(2025, 11, 28):
        w *= 4.0                                   # Black Friday 2025
    return w


order_days = [days[i] for i in pick(range(len(days)), [day_weight(d) for d in days], size=N_ORDERS)]
hour_weights = [1, 0.5, 0.3, 0.2, 0.2, 0.3, 0.6, 1, 2, 3, 3, 4, 5, 5, 4, 4, 4, 5, 6, 7, 8, 8, 6, 3]
order_hours = pick(range(24), hour_weights, size=N_ORDERS)

is_guest = rng.random(N_ORDERS) < 0.15
buyer = pick(customers["web_customer_id"], propensity, size=N_ORDERS)
status = pick(["completed", "cancelled", "pending"], [0.95, 0.03, 0.02], size=N_ORDERS)
use_utc_z = rng.random(N_ORDERS) < 0.10

rows = []
for i in range(N_ORDERS):
    cust = "" if is_guest[i] else buyer[i]
    zone = ZoneInfo(customer_zone[cust] if cust else pick([c[2] for c in CITIES], [c[3] for c in CITIES]))
    # Build the moment in Toronto business-day terms, then express it in the shopper's zone.
    local_tor = datetime(order_days[i].year, order_days[i].month, order_days[i].day, int(order_hours[i]),
                         int(rng.integers(0, 60)), int(rng.integers(0, 60)), tzinfo=ZoneInfo("America/Toronto"))
    instant = local_tor.astimezone(UTC)            # round-trip through UTC = always a real instant
    shopper_local = instant.astimezone(zone)
    placed_at = instant.strftime("%Y-%m-%dT%H:%M:%SZ") if use_utc_z[i] else shopper_local.isoformat(timespec="seconds")
    rows.append((f"WO{i + 1:07d}", cust, placed_at, status[i], "CAD", shopper_local.strftime("%Y-%m-%d %H:%M:%S")))

orders = pd.DataFrame(rows, columns=["web_order_id", "web_customer_id", "placed_at", "status", "currency", "_naive"])

# ---------------------------------------------------------------- 5. order items
item_rows = []
sku_weights = 1 / products["unit_price"] ** 0.5      # cheaper items sell more often
for oid in orders["web_order_id"]:
    n_lines = int(pick([1, 2, 3, 4], [0.55, 0.28, 0.12, 0.05]))
    for line in range(1, n_lines + 1):
        p = products.iloc[int(pick(range(N_PRODUCTS), sku_weights))]
        qty = int(pick([1, 2, 3], [0.85, 0.12, 0.03]))
        gross = qty * p["unit_price"]
        discount = round(gross * rng.uniform(0.10, 0.30), 2) if rng.random() < 0.30 else 0.0
        item_rows.append([oid, line, p["sku"], qty, p["unit_price"], discount, p["unit_cost"]])
items = pd.DataFrame(item_rows, columns=["web_order_id", "line_number", "sku", "quantity",
                                         "unit_price", "line_discount", "unit_cost"])

# ---------------------------------------------------------------- 6. inject defects
expected = {"seed": SEED, "generator_version": GENERATOR_VERSION, "defects": {}}


def sample_idx(pool, rate):
    """Pick a fixed share of rows from a pool, without replacement."""
    n = max(1, round(len(pool) * rate))
    return list(rng.choice(pool, size=n, replace=False))


# D2: messy emails (normalize, keep)
d2 = sample_idx(customers.index, 0.05)
customers.loc[d2, "email"] = [f"  {e.upper()} " if k % 2 else e.title() for k, e in enumerate(customers.loc[d2, "email"])]
expected["defects"]["D2_messy_email"] = sorted(customers.loc[d2, "web_customer_id"].tolist())

# D3: messy category text (normalize, keep)
d3 = sample_idx(products.index, 0.05)
products.loc[d3, "category"] = [c.lower() + "  " for c in products.loc[d3, "category"]]
expected["defects"]["D3_messy_category"] = sorted(products.loc[d3, "sku"].tolist())

# D4: timestamp without offset -> reject order, its lines become PARENT_REJECTED
valid_completed = orders.index[orders["status"] == "completed"]
d4 = sample_idx(valid_completed, 0.005)
orders.loc[d4, "placed_at"] = orders.loc[d4, "_naive"]
d4_ids = set(orders.loc[d4, "web_order_id"])
expected["defects"]["D4_missing_tz_orders"] = sorted(d4_ids)

# Lines eligible for line-level defects: completed orders with a valid timestamp
eligible_orders = set(orders.loc[orders["status"] == "completed", "web_order_id"]) - d4_ids
pool = items.index[items["web_order_id"].isin(eligible_orders)].tolist()


def take(rate):
    """Pick rows for one defect and remove them from the pool so defects never overlap."""
    chosen = sample_idx(pool, rate)
    for c in chosen:
        pool.remove(c)
    return chosen


def line_key(idx):
    return [f"{items.at[i, 'web_order_id']}#{items.at[i, 'line_number']}" for i in idx]


d7 = take(0.003)
items.loc[d7, "sku"] = "SKU-99999"
expected["defects"]["D7_unknown_sku"] = line_key(d7)

d8 = take(0.002)
items.loc[d8, "quantity"] = [0 if k % 2 else -1 for k in range(len(d8))]
expected["defects"]["D8_invalid_quantity"] = line_key(d8)

d9 = take(0.005)
items.loc[d9, "line_discount"] = (items.loc[d9, "quantity"] * items.loc[d9, "unit_price"] * 1.5).round(2)
expected["defects"]["D9_invalid_discount"] = line_key(d9)

# D6: orphan lines (point to orders that don't exist)
orphans = items.loc[take(0.003)].copy()          # copy clean lines, then break their order reference
n_orphans = len(orphans)
orphans["web_order_id"] = [f"WO9{k:06d}" for k in range(1, n_orphans + 1)]
orphans["line_number"] = 1
expected["defects"]["D6_orphan_lines"] = [f"{o}#1" for o in orphans["web_order_id"]]

# D5: exact duplicate lines (copies of clean lines)
d5 = take(0.01)
dupe_lines = items.loc[d5].copy()
expected["defects"]["D5_duplicate_lines"] = line_key(d5)

# D1: exact duplicate customer rows
d1 = sample_idx([i for i in customers.index if i not in d2], 0.01)
dupe_customers = customers.loc[d1].copy()
expected["defects"]["D1_duplicate_customers"] = sorted(customers.loc[d1, "web_customer_id"].tolist())

# Assemble final files, shuffled so problems aren't neatly at the bottom
customers = pd.concat([customers, dupe_customers]).sample(frac=1, random_state=SEED).reset_index(drop=True)
items = pd.concat([items, dupe_lines, orphans]).sample(frac=1, random_state=SEED).reset_index(drop=True)
orders = orders.drop(columns="_naive")

# Money as fixed 2-decimal text, the way a source system would export it
for col in ["unit_price", "line_discount", "unit_cost"]:
    items[col] = items[col].map(lambda v: f"{v:.2f}")
for col in ["unit_price", "unit_cost"]:
    products[col] = products[col].map(lambda v: f"{v:.2f}")

# Summary counts the cleaning should reproduce
excluded = set(orders.loc[orders["status"] != "completed", "web_order_id"])
expected["expected_counts"] = {
    "web_customers_raw_rows": len(customers),
    "web_customers_unique": N_CUSTOMERS,
    "web_orders_raw_rows": len(orders),
    "web_orders_excluded_status": len(excluded),
    "web_orders_rejected_missing_tz": len(d4_ids),
    "web_orders_accepted": len(orders) - len(excluded) - len(d4_ids),
    "guest_orders": int((orders["web_customer_id"] == "").sum()),
    "web_order_items_raw_rows": len(items),
    "lines_duplicate": len(d5),
    "lines_orphan": n_orphans,
    "lines_unknown_sku": len(d7),
    "lines_invalid_quantity": len(d8),
    "lines_invalid_discount": len(d9),
    "lines_parent_rejected": int(items["web_order_id"].isin(d4_ids).sum()),
    "lines_parent_excluded_status": int(items["web_order_id"].isin(excluded).sum()),
}

# ---------------------------------------------------------------- 7. write files
OUT.mkdir(parents=True, exist_ok=True)
files = {"stores.csv": stores, "products.csv": products, "web_customers.csv": customers,
         "web_orders.csv": orders, "web_order_items.csv": items}
manifest = {"seed": SEED, "generator_version": GENERATOR_VERSION,
            "date_range": [START.isoformat(), END.isoformat()], "files": {}}
for name, df in files.items():
    path = OUT / name
    df.to_csv(path, index=False)
    manifest["files"][name] = {"rows": len(df), "sha256": hashlib.sha256(path.read_bytes()).hexdigest()}

(OUT / "_manifest.json").write_text(json.dumps(manifest, indent=2))
(OUT / "_expected_outcomes.json").write_text(json.dumps(expected, indent=2))

print(json.dumps(manifest["files"], indent=2))
print(json.dumps(expected["expected_counts"], indent=2))
