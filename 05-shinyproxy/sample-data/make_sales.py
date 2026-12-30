#!/usr/bin/env python3
"""Write sales.csv, the shared sample data for the demo.

Two things are planted for an agent to find:
  - returns jump for one product, from one supplier, after a date
  - the file is untidy: repeated orders, mixed spellings, missing values

The seed is fixed, so the file is the same every time.

Run:  python3 make_sales.py
"""

import csv
import datetime as dt
import pathlib
import random

ROWS = 4000
PRODUCTS = {
    "Trail Jacket": (129.0, ["Northwind", "Contoso"]),
    "Day Pack": (79.0, ["Contoso", "Fabrikam"]),
    "Hiking Boots": (149.0, ["Northwind", "Fabrikam"]),
    "Camp Stove": (59.0, ["Fabrikam"]),
    "Headlamp": (34.0, ["Contoso"]),
    "Water Filter": (44.0, ["Northwind"]),
}
REGIONS = ["East", "West", "North", "South"]
REASONS = ["Wrong size", "Changed mind", "Damaged in transit"]
BAD_FROM = dt.date(2026, 8, 15)


def main():
    rng = random.Random(1973)
    start = dt.date(2026, 1, 1)
    rows = []
    for number in range(ROWS):
        day = start + dt.timedelta(days=rng.randrange(334))
        product = rng.choice(list(PRODUCTS))
        price, suppliers = PRODUCTS[product]
        supplier = rng.choice(suppliers)
        bad = (product == "Trail Jacket" and supplier == "Contoso"
               and day >= BAD_FROM)
        returned = rng.random() < (0.38 if bad else 0.05)
        reason = ""
        if returned:
            reason = ("Zipper failed" if bad and rng.random() < 0.85
                      else rng.choice(REASONS))
        region = rng.choice(REGIONS)
        if rng.random() < 0.06:
            region = rng.choice([region.upper(), region.lower(), f" {region}"])
        rows.append([
            f"SO-{100000 + number}", day.isoformat(), region, product,
            supplier, rng.randint(1, 4),
            "" if rng.random() < 0.015 else f"{price:.2f}",
            "yes" if returned else "no", reason,
        ])
    rows += rng.sample(rows, 45)
    rng.shuffle(rows)

    path = pathlib.Path(__file__).with_name("sales.csv")
    with open(path, "w", newline="", encoding="utf-8") as fh:
        out = csv.writer(fh, lineterminator="\n")
        out.writerow(["order_id", "order_date", "region", "product",
                      "supplier", "quantity", "unit_price", "returned",
                      "return_reason"])
        out.writerows(rows)
    print(f"{path.name}: {len(rows)} rows")


if __name__ == "__main__":
    main()
