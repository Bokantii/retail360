"""
Retail360 synthetic data generator (v1).

Creates fictional data for a Canadian luxury retailer with an online store and three
physical stores, then injects the defects listed in docs/defect_spec.md.
Same seed + same library versions -> identical files.

Run from the repo root:  python python/generate_data.py
Outputs (data/raw/):
  stores.csv, products.csv,
  web_customers.csv, web_orders.csv, web_order_items.csv,
  pos_customers.csv, pos_receipts.csv, pos_receipt_items.csv,
  returns.csv,
  _manifest.json            seed, row counts, checksums
  _expected_outcomes.json   the answer key: what the cleaning must produce
"""

import hashlib
import json
from collections import defaultdict
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from zoneinfo import ZoneInfo

import numpy as np
import pandas as pd
from faker import Faker

# =============================================================== settings
SEED = 42
GENERATOR_VERSION = "1.0.0"
START, END = date(2025, 1, 1), date(2026, 6, 30)   # 18 months, includes 3 DST changes
N_WEB_CUSTOMERS = 500
N_PRODUCTS = 100
N_WEB_ORDERS = 2000
N_POS_RECEIPTS = 2500
OUT = Path("data/raw")

rng = np.random.default_rng(SEED)   # every random choice comes from this seeded generator
Faker.seed(SEED)                    # Faker (names only) is seeded too
fake = Faker("en_CA")
UTC = timezone.utc
TORONTO = ZoneInfo("America/Toronto")

# =============================================================== reference data
STORES = [  # store_code, name, city, province, IANA time zone
    ("TOR01", "Toronto Flagship", "Toronto", "ON", "America/Toronto"),
    ("CAL01", "Calgary", "Calgary", "AB", "America/Edmonton"),
    ("VAN01", "Vancouver", "Vancouver", "BC", "America/Vancouver"),
    ("ONLINE", "Online Store", None, None, "America/Toronto"),
]
STORE_ZONE = {s[0]: s[4] for s in STORES}
CITY_STORE = {"Toronto": "TOR01", "Calgary": "CAL01", "Vancouver": "VAN01"}
CITIES = [("Toronto", "ON", "America/Toronto", 0.5),     # where web shoppers live
          ("Calgary", "AB", "America/Edmonton", 0.2),
          ("Vancouver", "BC", "America/Vancouver", 0.3)]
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
    """Weighted random choice that always uses the seeded rng."""
    w = np.array(weights, dtype=float)
    return rng.choice(options, size=size, p=w / w.sum())


def utc_text(dt):
    return dt.astimezone(UTC).strftime("%Y-%m-%dT%H:%M:%SZ")


def money(v):
    return f"{v:.2f}"


def day_weight(d, in_store):
    """Seasonality: holiday peak, Black Friday, Boxing Day, quiet Jan-Feb, busier weekends."""
    w = 1.0
    if d.weekday() >= 5:
        w *= 1.5 if in_store else 1.2
    if d.month in (1, 2):
        w *= 0.7
    if d.month == 11 and d.day >= 15:
        w *= 1.8
    if d.month == 12 and d.day <= 24:
        w *= 2.2
    if (d.month, d.day) == (12, 26):
        w *= 5.0 if in_store else 4.0               # Boxing Day
    if d.month == 12 and d.day >= 27:
        w *= 1.5
    if d.date() == date(2025, 11, 28):
        w *= 4.0                                    # Black Friday 2025
    return w


DAYS = pd.date_range(START, END, freq="D")

# =============================================================== 1. stores and products
stores = pd.DataFrame(STORES, columns=["store_code", "store_name", "city", "province", "iana_zone"])

cats = pick(list(CATEGORIES), [v[1] for v in CATEGORIES.values()], size=N_PRODUCTS)
products = pd.DataFrame({
    "sku": [f"SKU-{i:05d}" for i in range(1, N_PRODUCTS + 1)],
    "product_name": [pick(ITEMS[c], [1] * len(ITEMS[c])) for c in cats],
    "category": cats,
    "brand": pick(BRANDS, [1] * len(BRANDS), size=N_PRODUCTS),
})
products["unit_price"] = [round(CATEGORIES[c][0] * rng.lognormal(0, 0.35), -1) - 0.01 for c in cats]
products["unit_cost"] = (products["unit_price"] * rng.uniform(0.35, 0.55, N_PRODUCTS)).round(2)
PRICE = dict(zip(products["sku"], products["unit_price"]))
COST = dict(zip(products["sku"], products["unit_cost"]))
SKU_WEIGHTS = (1 / products["unit_price"] ** 0.5).tolist()     # cheaper items sell more often


def make_lines(n_lines_weights, discount_share):
    """Order lines for one order: list of (line_number, sku, qty, price, discount, cost)."""
    n_lines = int(pick([1, 2, 3, 4][:len(n_lines_weights)], n_lines_weights))
    out = []
    for line in range(1, n_lines + 1):
        sku = products["sku"].iloc[int(pick(range(N_PRODUCTS), SKU_WEIGHTS))]
        qty = int(pick([1, 2, 3], [0.85, 0.12, 0.03]))
        gross = qty * PRICE[sku]
        discount = round(gross * rng.uniform(0.10, 0.30), 2) if rng.random() < discount_share else 0.0
        out.append([line, sku, qty, PRICE[sku], discount, COST[sku]])
    return out


# =============================================================== 2. web customers
city_idx = pick(range(len(CITIES)), [c[3] for c in CITIES], size=N_WEB_CUSTOMERS)
firsts = [fake.first_name() for _ in range(N_WEB_CUSTOMERS)]
lasts = [fake.last_name() for _ in range(N_WEB_CUSTOMERS)]
propensity = rng.lognormal(0, 1.1, N_WEB_CUSTOMERS)            # long tail: a few big spenders
rank = pd.Series(propensity).rank(pct=True)
segment = np.where(rank > 0.95, "Platinum", np.where(rank > 0.80, "Gold", "Standard"))
has_loyalty = rng.random(N_WEB_CUSTOMERS) < 0.60
loyalty_pool = iter(rng.choice(np.arange(1_000_000, 9_999_999), size=2000, replace=False))


def clean_email(first, last, n):
    return f"{first}.{last}{n}@example.com".lower().replace(" ", "").replace("'", "")


web_customers = pd.DataFrame({
    "web_customer_id": [f"W{i:06d}" for i in range(1, N_WEB_CUSTOMERS + 1)],
    "loyalty_id": [f"L{next(loyalty_pool)}" if h else "" for h in has_loyalty],
    "first_name": firsts,
    "last_name": lasts,
    "email": [clean_email(f, l, i) for i, (f, l) in enumerate(zip(firsts, lasts), start=1)],
    "city": [CITIES[i][0] for i in city_idx],
    "province": [CITIES[i][1] for i in city_idx],
    "segment": segment,
    "source_updated_at": [utc_text(datetime(2024, 6, 1, tzinfo=UTC) + timedelta(seconds=int(s)))
                          for s in rng.integers(0, 200 * 86400, N_WEB_CUSTOMERS)],
})
web_zone = {cid: CITIES[i][2] for cid, i in zip(web_customers["web_customer_id"], city_idx)}

# =============================================================== 3. POS (store) customers
# Some store customers are the same people as web customers -> identity matching has work to do.
with_loyalty = web_customers.index[web_customers["loyalty_id"] != ""].tolist()
without_loyalty = web_customers.index[web_customers["loyalty_id"] == ""].tolist()
shared_loyalty = list(rng.choice(with_loyalty, size=120, replace=False))        # same loyalty ID
email_match = list(rng.choice(without_loyalty, size=40, replace=False))         # no loyalty, same email
remaining = [i for i in with_loyalty if i not in shared_loyalty]
email_conflict = list(rng.choice(remaining, size=5, replace=False))              # same email, different loyalty ID

pos_rows = []
for i in shared_loyalty:
    w = web_customers.loc[i]
    pos_rows.append(dict(loyalty_id=w.loyalty_id, first_name=w.first_name, last_name=w.last_name,
                         email=w.email, city=w.city, province=w.province, kind="shared_loyalty", web=w.web_customer_id))
for k, i in enumerate(email_match):
    w = web_customers.loc[i]
    # every second one has different casing in the store system -> only matches after normalizing
    pos_rows.append(dict(loyalty_id="", first_name=w.first_name, last_name=w.last_name,
                         email=w.email.upper() if k % 2 else w.email, city=w.city, province=w.province,
                         kind="email_match", web=w.web_customer_id))
for i in email_conflict:
    w = web_customers.loc[i]
    pos_rows.append(dict(loyalty_id=f"L{next(loyalty_pool)}", first_name=fake.first_name(), last_name=w.last_name,
                         email=w.email, city=w.city, province=w.province, kind="email_conflict", web=w.web_customer_id))
for n in range(135):                                                             # new people
    f, l = fake.first_name(), fake.last_name()
    c = CITIES[int(pick(range(3), [c[3] for c in CITIES]))]
    pos_rows.append(dict(loyalty_id=f"L{next(loyalty_pool)}" if rng.random() < 0.6 else "",
                         first_name=f, last_name=l, email=clean_email(f, l, 5000 + n),
                         city=c[0], province=c[1], kind="new", web=""))

order = rng.permutation(len(pos_rows))
pos_customers = pd.DataFrame([pos_rows[i] for i in order])
pos_customers.insert(0, "pos_customer_id", [f"P{i:06d}" for i in range(1, len(pos_customers) + 1)])
pos_propensity = rng.lognormal(0, 1.1, len(pos_customers))
pos_rank = pd.Series(pos_propensity).rank(pct=True)
pos_customers["segment"] = np.where(pos_rank > 0.95, "Platinum", np.where(pos_rank > 0.80, "Gold", "Standard"))
pos_customers["source_updated_at"] = [utc_text(datetime(2024, 6, 1, tzinfo=UTC) + timedelta(seconds=int(s)))
                                      for s in rng.integers(0, 200 * 86400, len(pos_customers))]
identity_truth = {"shared_loyalty_pairs": len(shared_loyalty), "email_match_pairs": len(email_match),
                  "email_conflicts_not_merged": len(email_conflict)}
pos_customers_out = pos_customers[["pos_customer_id", "loyalty_id", "first_name", "last_name", "email",
                                   "city", "province", "segment", "source_updated_at"]].copy()

# =============================================================== 4. web orders and lines
order_days = [DAYS[i] for i in pick(range(len(DAYS)), [day_weight(d, False) for d in DAYS], size=N_WEB_ORDERS)]
WEB_HOURS = [1, 0.5, 0.3, 0.2, 0.2, 0.3, 0.6, 1, 2, 3, 3, 4, 5, 5, 4, 4, 4, 5, 6, 7, 8, 8, 6, 3]
order_hours = pick(range(24), WEB_HOURS, size=N_WEB_ORDERS)
is_guest = rng.random(N_WEB_ORDERS) < 0.15
buyer = pick(web_customers["web_customer_id"], propensity, size=N_WEB_ORDERS)
web_status = pick(["completed", "cancelled", "pending"], [0.95, 0.03, 0.02], size=N_WEB_ORDERS)
use_utc_z = rng.random(N_WEB_ORDERS) < 0.10

web_orders_rows, web_item_rows = [], []
sale_instant = {}                              # (system, order ref) -> UTC instant, used for returns
for i in range(N_WEB_ORDERS):
    oid = f"WO{i + 1:07d}"
    cust = "" if is_guest[i] else buyer[i]
    zone = ZoneInfo(web_zone[cust] if cust else pick([c[2] for c in CITIES], [c[3] for c in CITIES]))
    d = order_days[i]
    local_tor = datetime(d.year, d.month, d.day, int(order_hours[i]), int(rng.integers(0, 60)),
                         int(rng.integers(0, 60)), tzinfo=TORONTO)
    instant = local_tor.astimezone(UTC)        # round trip through UTC -> always a real instant
    shopper_local = instant.astimezone(zone)
    placed_at = utc_text(instant) if use_utc_z[i] else shopper_local.isoformat(timespec="seconds")
    web_orders_rows.append([oid, cust, placed_at, web_status[i], "CAD", shopper_local.strftime("%Y-%m-%d %H:%M:%S")])
    sale_instant[("WEB", oid)] = instant
    for ln in make_lines([0.55, 0.28, 0.12, 0.05], 0.30):
        web_item_rows.append([oid] + ln)

web_orders = pd.DataFrame(web_orders_rows, columns=["web_order_id", "web_customer_id", "placed_at",
                                                    "status", "currency", "_naive"])
web_items = pd.DataFrame(web_item_rows, columns=["web_order_id", "line_number", "sku", "quantity",
                                                 "unit_price", "line_discount", "unit_cost"])

# =============================================================== 5. POS receipts and lines
store_pick = pick(["TOR01", "CAL01", "VAN01"], [0.45, 0.25, 0.30], size=N_POS_RECEIPTS)
receipt_days = [DAYS[i] for i in pick(range(len(DAYS)), [day_weight(d, True) for d in DAYS], size=N_POS_RECEIPTS)]
STORE_HOURS = list(range(10, 21))              # stores open 10:00-21:00 local
STORE_HOUR_W = [1, 2, 3, 3, 3, 3, 4, 4, 4, 3, 2]
pos_status = pick(["completed", "voided"], [0.98, 0.02], size=N_POS_RECEIPTS)
pos_guest = rng.random(N_POS_RECEIPTS) < 0.35
receipt_counter = defaultdict(int)
cust_by_city = {c: pos_customers.index[pos_customers["city"] == c].tolist() for c in CITY_STORE}

pos_receipt_rows, pos_item_rows = [], []
for i in range(N_POS_RECEIPTS):
    store = store_pick[i]
    zone = ZoneInfo(STORE_ZONE[store])
    terminal = f"T{int(rng.integers(1, 5))}"
    receipt_counter[(store, terminal)] += 1
    receipt_no = f"{receipt_counter[(store, terminal)]:06d}"   # only unique within store + terminal
    d = receipt_days[i]
    local = datetime(d.year, d.month, d.day, int(pick(STORE_HOURS, STORE_HOUR_W)), int(rng.integers(0, 60)),
                     int(rng.integers(0, 60)), tzinfo=zone).astimezone(UTC).astimezone(zone)
    city = [c for c, s in CITY_STORE.items() if s == store][0]
    cust = ""
    if not pos_guest[i] and cust_by_city[city]:
        idx = cust_by_city[city]
        cust = pos_customers.loc[int(pick(idx, pos_propensity[idx])), "pos_customer_id"]
    offset = local.strftime("%z")
    offset = f"{offset[:3]}:{offset[3:]}" if rng.random() < 0.30 else ""   # 30% of terminals send an offset
    pos_receipt_rows.append([store, terminal, receipt_no, cust, local.strftime("%Y-%m-%d %H:%M:%S"),
                             offset, pos_status[i], "CAD"])
    sale_instant[("POS", (store, terminal, receipt_no))] = local.astimezone(UTC)
    for ln in make_lines([0.60, 0.30, 0.10], 0.20):
        pos_item_rows.append([store, terminal, receipt_no] + ln)

pos_receipts = pd.DataFrame(pos_receipt_rows, columns=["store_code", "terminal_id", "receipt_number",
                                                       "pos_customer_id", "sold_at_local", "utc_offset",
                                                       "status", "currency"])
pos_items = pd.DataFrame(pos_item_rows, columns=["store_code", "terminal_id", "receipt_number", "line_number",
                                                 "sku", "quantity", "unit_price", "line_discount", "unit_cost"])

# =============================================================== 6. inject defects
expected = {"seed": SEED, "generator_version": GENERATOR_VERSION, "identity": identity_truth, "defects": {}}


def sample_idx(pool, n):
    return list(rng.choice(pool, size=n, replace=False))


def take(pool, n):
    """Pick n rows from a pool and remove them, so no row ever gets two defects."""
    chosen = sample_idx(pool, n)
    for c in chosen:
        pool.remove(c)
    return chosen


# ---- web customers: D1 duplicates, D2 messy emails
d2 = sample_idx(web_customers.index, round(N_WEB_CUSTOMERS * 0.05))
web_customers.loc[d2, "email"] = [f"  {e.upper()} " if k % 2 else e.title()
                                  for k, e in enumerate(web_customers.loc[d2, "email"])]
expected["defects"]["D2_messy_email"] = sorted(web_customers.loc[d2, "web_customer_id"])
d1 = sample_idx([i for i in web_customers.index if i not in d2], 5)
dupe_web_customers = web_customers.loc[d1].copy()
expected["defects"]["D1_duplicate_web_customers"] = sorted(web_customers.loc[d1, "web_customer_id"])

# ---- products: D3 messy category
d3 = sample_idx(products.index, 5)
products.loc[d3, "category"] = [c.lower() + "  " for c in products.loc[d3, "category"]]
expected["defects"]["D3_messy_category"] = sorted(products.loc[d3, "sku"])

# ---- web orders: D4 timestamp without offset
completed_web = web_orders.index[web_orders["status"] == "completed"].tolist()
d4 = take(completed_web, 10)
web_orders.loc[d4, "placed_at"] = web_orders.loc[d4, "_naive"]
d4_ids = set(web_orders.loc[d4, "web_order_id"])
expected["defects"]["D4_web_missing_tz"] = sorted(d4_ids)
web_ok_orders = set(web_orders.loc[completed_web, "web_order_id"])            # completed and valid
web_line_pool = web_items.index[web_items["web_order_id"].isin(web_ok_orders)].tolist()


def line_key_web(idx):
    return [f"{web_items.at[i, 'web_order_id']}#{web_items.at[i, 'line_number']}" for i in idx]


# ---- web lines: D6-D9
d7 = take(web_line_pool, 9)
web_items.loc[d7, "sku"] = "SKU-99999"
expected["defects"]["D7_web_unknown_sku"] = line_key_web(d7)
d8 = take(web_line_pool, 6)
web_items.loc[d8, "quantity"] = [0 if k % 2 else -1 for k in range(len(d8))]
expected["defects"]["D8_web_invalid_quantity"] = line_key_web(d8)
d9 = take(web_line_pool, 15)
web_items.loc[d9, "line_discount"] = (web_items.loc[d9, "quantity"] * web_items.loc[d9, "unit_price"] * 1.5).round(2)
expected["defects"]["D9_web_invalid_discount"] = line_key_web(d9)
d6 = take(web_line_pool, 9)
web_orphans = web_items.loc[d6].copy()
web_orphans["web_order_id"] = [f"WO9{k:06d}" for k in range(1, len(d6) + 1)]
web_orphans["line_number"] = 1
expected["defects"]["D6_web_orphan_lines"] = [f"{o}#1" for o in web_orphans["web_order_id"]]
d5 = take(web_line_pool, 31)
web_dupe_lines = web_items.loc[d5].copy()
expected["defects"]["D5_web_duplicate_lines"] = line_key_web(d5)

# ---- POS receipts: P1-P6 (each on a different completed receipt)
completed_pos = pos_receipts.index[pos_receipts["status"] == "completed"].tolist()


def receipt_key(i):
    r = pos_receipts.loc[i]
    return f"{r.store_code.strip().upper()}|{r.terminal_id}|{r.receipt_number}"


p1 = take(completed_pos, 50)                                     # messy store code -> normalize, keep
pos_receipts.loc[p1, "store_code"] = [s.lower() + " " for s in pos_receipts.loc[p1, "store_code"]]
expected["defects"]["P1_messy_store_code"] = [receipt_key(i) for i in p1]

p2 = take(completed_pos, 3)                                      # store not in the store list
p2_keys = [receipt_key(i) for i in p2]
pos_receipts.loc[p2, "store_code"] = "MTL01"


def set_time(i, local_text, offset=""):
    pos_receipts.loc[i, "sold_at_local"] = local_text
    pos_receipts.loc[i, "utc_offset"] = offset


# DST cases. Stores are closed at these hours: these rows simulate terminal clock / batch-upload
# errors, so the timezone policy is proven on real gap and overlap times.
p3 = take([i for i in completed_pos if pos_receipts.at[i, "store_code"] in ("TOR01", "VAN01")], 2)
for i, ts in zip(p3, ["2025-03-09 02:30:00", "2026-03-08 02:15:00"]):     # spring-forward gap
    set_time(i, ts)
p4 = take([i for i in completed_pos if pos_receipts.at[i, "store_code"] in ("TOR01", "CAL01")], 2)
for i in p4:
    set_time(i, "2025-11-02 01:30:00")                                     # fall-back overlap, no offset
p5 = take([i for i in completed_pos if pos_receipts.at[i, "store_code"] == "TOR01"], 2)
for i, off in zip(p5, ["-04:00", "-05:00"]):
    set_time(i, "2025-11-02 01:20:00", off)                                # overlap, offset resolves it
p6 = take([i for i in completed_pos if pos_receipts.at[i, "store_code"] == "VAN01"], 1)
pos_receipts.loc[p6, "utc_offset"] = "-05:00"                              # offset disagrees with Vancouver

expected["defects"]["P2_unknown_store"] = [k.replace(k.split("|")[0], "MTL01", 1) for k in p2_keys]
expected["defects"]["P3_nonexistent_local_time"] = [receipt_key(i) for i in p3]
expected["defects"]["P4_ambiguous_local_time"] = [receipt_key(i) for i in p4]
expected["defects"]["P5_ambiguous_resolved_by_offset"] = [receipt_key(i) for i in p5]
expected["defects"]["P6_offset_conflict"] = [receipt_key(i) for i in p6]

# fix the sale instants of the resolved overlap receipts (they are real sales)
for i, off in zip(p5, ["-04:00", "-05:00"]):
    r = pos_receipts.loc[i]
    sale_instant[("POS", (r.store_code, r.terminal_id, r.receipt_number))] = \
        datetime.fromisoformat(f"2025-11-02T01:20:00{off}").astimezone(UTC)

pos_rejected = {(pos_receipts.at[i, "store_code"] if i not in p2 else None, pos_receipts.at[i, "terminal_id"],
                 pos_receipts.at[i, "receipt_number"]) for i in p3 + p4 + p6}
pos_rejected_idx = set(p2 + p3 + p4 + p6)
pos_ok_idx = [i for i in pos_receipts.index if pos_receipts.at[i, "status"] == "completed" and i not in pos_rejected_idx]
pos_ok_keys = {(pos_receipts.at[i, "store_code"].strip().upper(), pos_receipts.at[i, "terminal_id"],
                pos_receipts.at[i, "receipt_number"]) for i in pos_ok_idx}
# POS lines still carry the original (clean) store code; lines of messy-code receipts must use it too
pos_items["_key"] = list(zip(pos_items["store_code"], pos_items["terminal_id"], pos_items["receipt_number"]))
pos_line_pool = pos_items.index[pos_items["_key"].isin(pos_ok_keys)].tolist()
# a receipt's lines must reference its store code; MTL01 receipts' lines get MTL01 too
for i in p2:
    r = pos_receipts.loc[i]
    orig = [k for k in pos_items["_key"].unique() if k[1] == r.terminal_id and k[2] == r.receipt_number
            and (k[0], k[1], k[2]) not in pos_ok_keys]


def line_key_pos(idx):
    return [f"{pos_items.at[i, 'store_code']}|{pos_items.at[i, 'terminal_id']}|{pos_items.at[i, 'receipt_number']}"
            f"#{pos_items.at[i, 'line_number']}" for i in idx]


p8 = take(pos_line_pool, 12)
pos_items.loc[p8, "line_discount"] = (pos_items.loc[p8, "quantity"] * pos_items.loc[p8, "unit_price"] * 1.5).round(2)
expected["defects"]["P8_pos_invalid_discount"] = line_key_pos(p8)
p7 = take(pos_line_pool, 30)
pos_dupe_lines = pos_items.loc[p7].copy()
expected["defects"]["P7_pos_duplicate_lines"] = line_key_pos(p7)

# Lines of the MTL01 receipts: point them at MTL01 as well, so they follow their (rejected) parent
for i, k in zip(p2, p2_keys):
    store, term, rno = k.split("|")
    mask = (pos_items["store_code"] == store) & (pos_items["terminal_id"] == term) & (pos_items["receipt_number"] == rno)
    pos_items.loc[mask, "store_code"] = "MTL01"

# =============================================================== 7. returns
# Only clean, accepted sale lines are returned normally; R-defects are added on top.
returnable = []                                # (system, ref, line, qty, net, sold_instant, store)
for i in web_line_pool:
    r = web_items.loc[i]
    net = r.quantity * r.unit_price - r.line_discount
    returnable.append(("WEB", r.web_order_id, int(r.line_number), int(r.quantity), net,
                       sale_instant[("WEB", r.web_order_id)], "ONLINE"))
for i in pos_line_pool:
    r = pos_items.loc[i]
    key = (r.store_code, r.terminal_id, r.receipt_number)
    net = r.quantity * r.unit_price - r.line_discount
    returnable.append(("POS", key, int(r.line_number), int(r.quantity), net, sale_instant[("POS", key)], r.store_code))

ret_rows = []
seq = 0
END_UTC = datetime(END.year, END.month, END.day, 23, 0, tzinfo=TORONTO)


def processed_text(instant, proc_store):
    """Online returns carry an offset (Toronto); in-store returns are store-local wall time."""
    if proc_store == "ONLINE":
        return instant.astimezone(TORONTO).isoformat(timespec="seconds")
    return instant.astimezone(ZoneInfo(STORE_ZONE[proc_store])).strftime("%Y-%m-%d %H:%M:%S")


def add_return(item, units, refund, when, proc_store, status="completed"):
    global seq
    seq += 1
    system, ref, line = item[0], item[1], item[2]
    ret_rows.append({
        "return_id": f"R{seq:06d}", "return_line": 1, "return_source": system,
        "original_order_id": ref if system == "WEB" else "",
        "original_store_code": ref[0] if system == "POS" else "",
        "original_terminal_id": ref[1] if system == "POS" else "",
        "original_receipt_number": ref[2] if system == "POS" else "",
        "original_line_number": line, "processing_store_code": proc_store,
        "processed_at": processed_text(when, proc_store), "status": status,
        "quantity": units, "refund_amount": money(refund)})
    return ret_rows[-1]["return_id"]


def store_time(base, store):
    """Move a return instant into store opening hours (local 11:00-19:00) on the same local day."""
    zone = ZoneInfo(STORE_ZONE[store])
    local = base.astimezone(zone)
    local = local.replace(hour=int(rng.integers(11, 19)), minute=int(rng.integers(0, 60)))
    return local.astimezone(UTC).astimezone(zone)


order_ret = rng.permutation(len(returnable))
fully_returned = []
normal_returns = 0
used = set()
for j in order_ret:
    item = returnable[j]
    system, ref, line, qty, net, sold, store = item
    if rng.random() > (0.09 if system == "WEB" else 0.03):
        continue
    used.add(j)
    unit_refund = round(net / qty, 2)
    proc = ("ONLINE" if rng.random() < 0.85 else str(pick(["TOR01", "CAL01", "VAN01"], [0.45, 0.25, 0.30]))) \
        if system == "WEB" else store
    first = sold + timedelta(days=int(rng.integers(1, 41)), hours=int(rng.integers(0, 6)))
    if proc != "ONLINE":
        first = store_time(first, proc)
    if first >= END_UTC:
        continue
    status = "cancelled" if rng.random() < 0.03 else "completed"
    if qty >= 2 and rng.random() < 0.4:                           # split return: 1 unit now, rest later
        add_return(item, 1, unit_refund, first, proc, status)
        second = first + timedelta(days=int(rng.integers(5, 21)))
        if proc != "ONLINE":
            second = store_time(second, proc)
        if second < END_UTC:
            add_return(item, qty - 1, round(net - unit_refund, 2), second, proc)
            normal_returns += 2
            if status == "completed":
                fully_returned.append((item, proc, second))
        else:
            normal_returns += 1
    else:
        add_return(item, qty, net, first, proc, status)
        normal_returns += 1
        if status == "completed":
            fully_returned.append((item, proc, first))

cancelled_returns = sum(1 for r in ret_rows if r["status"] == "cancelled")
free = [j for j in range(len(returnable)) if j not in used]

# R1 orphan returns: the original order doesn't exist
r1 = []
for k in range(3):
    sold = datetime(2025, 6, 1, tzinfo=UTC) + timedelta(days=30 * k)
    r1.append(add_return(("WEB", f"WO9{900 + k:06d}", 1, 1, 100.0, sold, "ONLINE"), 1, 99.99,
                         sold + timedelta(days=5), "ONLINE"))
# R2 over-returns: one more unit on a line that was already fully returned
r2 = []
for item, proc, when in [fully_returned[k] for k in sample_idx(range(len(fully_returned)), 3)]:
    later = when + timedelta(days=7)
    if proc != "ONLINE":
        later = store_time(later, proc)
    r2.append(add_return(item, 1, round(item[4] / item[3], 2), later, proc))
# R3 refund larger than the line value
r3 = []
for j in take(free, 3):
    item = returnable[j]
    when = item[5] + timedelta(days=10)
    r3.append(add_return(item, 1, round(item[4] * 2, 2), when, "ONLINE" if item[0] == "WEB" else item[6]))
# R4 return processed before the sale happened
r4 = []
for j in take(free, 2):
    item = returnable[j]
    when = item[5] - timedelta(days=3)
    r4.append(add_return(item, 1, round(item[4] / item[3], 2), when, "ONLINE" if item[0] == "WEB" else item[6]))

expected["defects"].update({"R1_orphan_returns": r1, "R2_over_returns": r2,
                            "R3_refund_too_high": r3, "R4_return_before_sale": r4})
returns = pd.DataFrame(ret_rows)

# =============================================================== 8. assemble and write
web_customers_out = pd.concat([web_customers, dupe_web_customers]).sample(frac=1, random_state=SEED)
web_items_out = pd.concat([web_items, web_dupe_lines, web_orphans]).sample(frac=1, random_state=SEED)
pos_items_out = pd.concat([pos_items, pos_dupe_lines]).drop(columns="_key").sample(frac=1, random_state=SEED)
returns_out = returns.sample(frac=1, random_state=SEED)
web_orders_out = web_orders.drop(columns="_naive")

for df, cols in [(web_items_out, ["unit_price", "line_discount", "unit_cost"]),
                 (pos_items_out, ["unit_price", "line_discount", "unit_cost"]),
                 (products, ["unit_price", "unit_cost"])]:
    for c in cols:
        df[c] = df[c].map(money)

web_excluded = (web_orders["status"] != "completed").sum()
pos_voided = (pos_receipts["status"] != "completed").sum()
lines_of = lambda df, keys: int(df.apply(lambda r: r["_k"] in keys, axis=1).sum())   # noqa: E731

pos_items_tmp = pos_items_out.copy()
pos_items_tmp["_k"] = list(zip(pos_items_tmp["store_code"], pos_items_tmp["terminal_id"], pos_items_tmp["receipt_number"]))
rejected_receipt_keys = {(pos_receipts.at[i, "store_code"].strip().upper(), pos_receipts.at[i, "terminal_id"],
                          pos_receipts.at[i, "receipt_number"]) for i in pos_rejected_idx}
voided_keys = {(pos_receipts.at[i, "store_code"].strip().upper(), pos_receipts.at[i, "terminal_id"],
                pos_receipts.at[i, "receipt_number"]) for i in pos_receipts.index if pos_receipts.at[i, "status"] != "completed"}

expected["expected_counts"] = {
    "web_customers_raw_rows": len(web_customers_out),
    "web_customers_duplicates": len(d1),
    "pos_customers_raw_rows": len(pos_customers_out),
    "canonical_customers": N_WEB_CUSTOMERS + len(pos_customers_out) - len(shared_loyalty) - len(email_match),
    "web_orders_raw_rows": len(web_orders_out),
    "web_orders_excluded_status": int(web_excluded),
    "web_orders_rejected": len(d4),
    "web_orders_accepted": int(len(web_orders_out) - web_excluded - len(d4)),
    "web_lines_raw_rows": len(web_items_out),
    "web_lines_duplicate": len(d5),
    "web_lines_orphan": len(d6),
    "web_lines_unknown_sku": len(d7),
    "web_lines_invalid_quantity": len(d8),
    "web_lines_invalid_discount": len(d9),
    "web_lines_parent_rejected": int(web_items_out["web_order_id"].isin(d4_ids).sum()),
    "web_lines_parent_excluded": int(web_items_out["web_order_id"].isin(
        set(web_orders.loc[web_orders["status"] != "completed", "web_order_id"])).sum()),
    "pos_receipts_raw_rows": len(pos_receipts),
    "pos_receipts_excluded_status": int(pos_voided),
    "pos_receipts_unknown_store": len(p2),
    "pos_receipts_nonexistent_time": len(p3),
    "pos_receipts_ambiguous_time": len(p4),
    "pos_receipts_offset_conflict": len(p6),
    "pos_receipts_accepted": int(len(pos_receipts) - pos_voided - len(pos_rejected_idx)),
    "pos_lines_raw_rows": len(pos_items_out),
    "pos_lines_duplicate": len(p7),
    "pos_lines_invalid_discount": len(p8),
    "pos_lines_parent_rejected": lines_of(pos_items_tmp, rejected_receipt_keys | {("MTL01", k.split("|")[1], k.split("|")[2]) for k in p2_keys}),
    "pos_lines_parent_excluded": lines_of(pos_items_tmp, voided_keys),
    "returns_raw_rows": len(returns_out),
    "returns_excluded_status": int(cancelled_returns),
    "returns_orphan": len(r1),
    "returns_over_return": len(r2),
    "returns_refund_too_high": len(r3),
    "returns_before_sale": len(r4),
    "returns_accepted": int(len(returns_out) - cancelled_returns - len(r1) - len(r2) - len(r3) - len(r4)),
}

OUT.mkdir(parents=True, exist_ok=True)
files = {"stores.csv": stores, "products.csv": products,
         "web_customers.csv": web_customers_out, "web_orders.csv": web_orders_out, "web_order_items.csv": web_items_out,
         "pos_customers.csv": pos_customers_out, "pos_receipts.csv": pos_receipts, "pos_receipt_items.csv": pos_items_out,
         "returns.csv": returns_out}
manifest = {"seed": SEED, "generator_version": GENERATOR_VERSION,
            "date_range": [START.isoformat(), END.isoformat()], "files": {}}
for name, df in files.items():
    path = OUT / name
    df.to_csv(path, index=False)
    manifest["files"][name] = {"rows": len(df), "sha256": hashlib.sha256(path.read_bytes()).hexdigest()}

(OUT / "_manifest.json").write_text(json.dumps(manifest, indent=2))
(OUT / "_expected_outcomes.json").write_text(json.dumps(expected, indent=2, default=str))
print(json.dumps({k: v["rows"] for k, v in manifest["files"].items()}, indent=2))
print(json.dumps(expected["expected_counts"], indent=2))
