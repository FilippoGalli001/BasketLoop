"""Independent reference for the next-expiring lot API (GET /api/mondaybrief/v1/lots/next, MondayBrief.Lots).

Definitions (same as the ObjectScript code):
- reference time = ship date at the time of day of the business clock (default: the clock, Monday 2026-12-14 07:30);
- lots of the item in order of expiration date (then lot id); the answer is the first lot that has quantity > 0, is not
  expired, has more than 21 days of shelf life at the reference time, is not in clearance and has free units
  (quantity - reserved);
- every lot before it is listed as skipped with the first reason that applies, in this order:
  ZERO_QUANTITY, EXPIRED, UNDER_21_DAYS, CLEARANCE, FULLY_RESERVED.
Cases: the data as loaded; ship date 15 Dec; after Sam reserves the 93 units of the 16:46 lot; PART001 after option C
(the 70 candy canes reserved, every lot in stock fully reserved).

Usage: python scripts/reference_next_lot.py data/crunchco   (needs pandas)
"""
import sys

import pandas as pd

DATA = sys.argv[1] if len(sys.argv) > 1 else "data/crunchco"
NOW = pd.Timestamp("2026-12-14 07:30:00")
MIN_SHELF = pd.Timedelta(days=21)

inv = pd.read_csv(f"{DATA}/productInventory.csv")
inv["exp"] = pd.to_datetime(inv.ExpirationDate)
inv["reserved"] = 0


def next_lot(item, ship_date=None, reserved=None):
    ref = NOW if ship_date is None else pd.Timestamp(f"{ship_date} {NOW.time()}")
    lots = inv[inv.ProductId == item].sort_values(["exp", "id"])
    skipped = []
    for _, lot in lots.iterrows():
        res = (reserved or {}).get(lot.id, 0)
        if lot.Quantity <= 0:
            reason = "ZERO_QUANTITY"
        elif lot.exp <= ref:
            reason = "EXPIRED"
        elif lot.exp - ref <= MIN_SHELF:
            reason = "UNDER_21_DAYS"
        elif lot.Quantity - res <= 0:
            reason = "FULLY_RESERVED"
        else:
            return lot, lot.Quantity - res, skipped
        skipped.append((lot.id[:8], int(lot.Quantity), str(lot.exp), reason))
    return None, 0, skipped


def show(title, item, **kw):
    lot, free, skipped = next_lot(item, **kw)
    print(f"\n{title}")
    if lot is None:
        print("  lot: none")
    else:
        print(f"  lot: {lot.id} free {free:.0f} of {lot.Quantity:.0f}, expires {lot.exp}, "
              f"pick by {lot.exp - MIN_SHELF}")
    for s in skipped:
        print("  skipped", *s)


show("PART004, Monday 7:30", "PART004")
show("PART004, ship date 2026-12-15", "PART004", ship_date="2026-12-15")
show("PART004, after Sam reserves the 16:46 lot", "PART004", reserved={"7c6c1fec-05e8-4c04-864c-c1be8d6d942e": 93})
full = {r.id: r.Quantity for _, r in inv[(inv.ProductId == "PART001") & (inv.Quantity > 0)].iterrows()}
show("PART001, after option C (every candy cane lot fully reserved)", "PART001", reserved=full)
show("PART001, Monday 7:30", "PART001")
