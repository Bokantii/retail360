"""Draws docs/diagrams/star_schema.svg: facts on the left and right, dimensions in the middle,
foreign-key rows lined up with their dimension so no relationship lines cross.
Run from the repo root: python docs/diagrams/make_star_schema.py"""
from pathlib import Path

W, ROW, HEAD = 1240, 26, 34
FONT = "font-family='Helvetica, Arial, sans-serif'"
FACT_FILL, DIM_FILL, HEAD_TXT = "#1f3a5f", "#3d6b8f", "#ffffff"

facts = {
    "FACT_SALES": ("one row per order line", [
        ("sales_line_key", "PK", ""), ("order_id", "", "count DISTINCT = orders"),
        ("date_key", "FK", "sale date"), ("customer_key", "FK", "-1 = guest"),
        ("product_key", "FK", ""), ("store_key", "FK", ""), ("channel_key", "FK", ""),
        ("units", "", ""), ("gross_amount", "", ""), ("discount_amount", "", ""),
        ("net_sales_amount", "", "merchandise sales"), ("cogs_amount", "", "")]),
    "FACT_RETURNS": ("one row per return event", [
        ("return_line_key", "PK", ""), ("original_order_id", "", ""),
        ("return_date_key", "FK", "return date"), ("customer_key", "FK", "of original sale"),
        ("product_key", "FK", ""), ("store_key", "FK", "store it was sold in"),
        ("channel_key", "FK", ""), ("processing_store_key", "", "where it came back"),
        ("returned_units", "", ""), ("refund_amount", "", "")]),
}
dims = [  # name, rows, which fact row (by name) links to it in each fact
    ("DIM_DATE", [("date_key", "PK", "YYYYMMDD"), ("calendar_date", "", ""), ("year_month", "", "")],
     "date_key", "return_date_key"),
    ("DIM_CUSTOMER", [("customer_key", "PK", "-1 Unknown"), ("canonical_customer_id", "", "no names/emails"),
                      ("segment / shopper_type", "", "")], "customer_key", "customer_key"),
    ("DIM_PRODUCT", [("product_key", "PK", ""), ("sku", "", ""), ("category / brand", "", "")],
     "product_key", "product_key"),
    ("DIM_STORE", [("store_key", "PK", ""), ("store_code", "", "incl. ONLINE"), ("iana_zone", "", "")],
     "store_key", "store_key"),
    ("DIM_CHANNEL", [("channel_key", "PK", ""), ("channel_name", "", "Online / In-store")],
     "channel_key", "channel_key"),
]

out = []


def box(x, y, w, title, subtitle, rows, fill):
    h = HEAD + ROW * len(rows)
    out.append(f"<rect x='{x}' y='{y}' width='{w}' height='{h}' rx='6' fill='#ffffff' stroke='{fill}' stroke-width='2'/>")
    out.append(f"<rect x='{x}' y='{y}' width='{w}' height='{HEAD}' rx='6' fill='{fill}'/>")
    out.append(f"<rect x='{x}' y='{y + HEAD - 6}' width='{w}' height='6' fill='{fill}'/>")
    label = title if not subtitle else f"{title}  <tspan font-weight='normal' font-size='12'>({subtitle})</tspan>"
    out.append(f"<text x='{x + 10}' y='{y + 22}' {FONT} font-size='15' font-weight='bold' fill='{HEAD_TXT}'>{label}</text>")
    centers = {}
    for i, (name, key, note) in enumerate(rows):
        ry = y + HEAD + i * ROW
        if i % 2:
            out.append(f"<rect x='{x + 2}' y='{ry}' width='{w - 4}' height='{ROW}' fill='#f2f6fa'/>")
        weight = "bold" if key == "PK" else "normal"
        out.append(f"<text x='{x + 10}' y='{ry + 17}' {FONT} font-size='13' font-weight='{weight}' fill='#1b1b1b'>{name}</text>")
        if key:
            colour = "#b8860b" if key == "PK" else "#2e7d32"
            out.append(f"<text x='{x + w * 0.52}' y='{ry + 17}' {FONT} font-size='11' font-weight='bold' fill='{colour}'>{key}</text>")
        if note:
            out.append(f"<text x='{x + w * 0.6}' y='{ry + 17}' {FONT} font-size='11' fill='#5f6b76'>{note}</text>")
        centers[name] = ry + ROW / 2
    return h, centers


# layout
fx_left, fx_right, fw = 30, W - 30 - 360, 360
dw = 330
dx = (W - dw) / 2
y = 70
dim_pos = []
for name, rows, _, _ in dims:
    h, centers = box(dx, y, dw, name, "", rows, DIM_FILL)
    dim_pos.append((y, h, centers))
    y += h + 22
total_h = y + 20

h_s, sales_rows = box(fx_left, 120, fw, "FACT_SALES", facts["FACT_SALES"][0], facts["FACT_SALES"][1], FACT_FILL)
h_r, ret_rows = box(fx_right, 140, fw, "FACT_RETURNS", facts["FACT_RETURNS"][0], facts["FACT_RETURNS"][1], FACT_FILL)


def link(x1, y1, x2, y2):
    """Fact row (many side) -> dimension key (one side), with crow's-foot and bar markers."""
    stub = 22 if x2 > x1 else -22          # short straight ends so the 1 / * markers sit clear of the curve
    a, b = x1 + stub, x2 - stub
    out.append(f"<path d='M{x1},{y1} L{a},{y1} C{(a + b) / 2},{y1} {(a + b) / 2},{y2} {b},{y2} L{x2},{y2}' "
               f"fill='none' stroke='#7a8a99' stroke-width='1.6'/>")


for (name, rows, s_fk, r_fk), (dy, dh, centers) in zip(dims, dim_pos):
    key_y = centers[rows[0][0]]
    link(fx_left + fw, sales_rows[s_fk], dx, key_y)
    link(fx_right, ret_rows[r_fk], dx + dw, key_y)
    # "1" marker at the dimension side, "*" (many) at the fact side
    out.append(f"<text x='{dx - 14}' y='{key_y - 4}' {FONT} font-size='12' fill='#3d6b8f' font-weight='bold'>1</text>")
    out.append(f"<text x='{dx + dw + 6}' y='{key_y - 4}' {FONT} font-size='12' fill='#3d6b8f' font-weight='bold'>1</text>")
    out.append(f"<text x='{fx_left + fw + 5}' y='{sales_rows[s_fk] - 4}' {FONT} font-size='13' fill='#1f3a5f' font-weight='bold'>*</text>")
    out.append(f"<text x='{fx_right - 12}' y='{ret_rows[r_fk] - 4}' {FONT} font-size='13' fill='#1f3a5f' font-weight='bold'>*</text>")

header = [f"<svg xmlns='http://www.w3.org/2000/svg' width='{W}' height='{total_h}' viewBox='0 0 {W} {total_h}'>",
          f"<rect width='100%' height='100%' fill='#ffffff'/>",
          f"<text x='{W / 2}' y='32' text-anchor='middle' {FONT} font-size='20' font-weight='bold' fill='#1b1b1b'>"
          f"Retail360 star schema</text>",
          f"<text x='{W / 2}' y='54' text-anchor='middle' {FONT} font-size='13' fill='#5f6b76'>"
          f"One-to-many, single-direction relationships · sales dated by sale date, refunds by return date</text>"]
legend_y = total_h - 14
footer = [f"<text x='30' y='{legend_y}' {FONT} font-size='11' fill='#5f6b76'>"
          f"PK primary key · FK foreign key · 1 = one side · * = many side · facts are not joined to each other</text>",
          "</svg>"]
Path("docs/diagrams/star_schema.svg").write_text("\n".join(header + out + footer))
print("wrote docs/diagrams/star_schema.svg", W, total_h)
