"""Measured: what the rules of BasketLoop change against a plain baseline, on the CrunchCo CSVs (snapshot Friday
11 Dec 2026, business clock Monday 14 Dec 07:30). Prints the two tables of the README section "Measured" in Markdown.

1. Picking, Monday 14 to Thursday 24 Dec 2026.
   - Every morning at 07:30 the open lines (orders Open or PartialShip, quantity not shipped yet) due by that day are
     picked, oldest first (requested ship date, placed date, order id, line number). A line ships only whole: every
     component of its basket (BOM), else it waits.
   - Stock: the lots of the snapshot. Trucks are not counted (in the app a truck is stock only once Sam confirms it at
     the dock); no new orders after the snapshot. The same for every rule.
   - Rules for the lots of a component:
     - FEFO without the 21-day check: earliest expiry first among the lots not expired at the pick;
     - any shippable lot: a lot with more than 21 days left, in random order (mean of 30 seeded runs). The CSVs have
       no receipt date, so there is no FIFO baseline;
     - BasketLoop: earliest expiry first among the lots with more than 21 days left (BasketLoop.Lots, Reservations).
   - Shipped short-dated: units picked from lots with 21 days or less left at the pick (no rule ships expired lots).
   - Stock lost: units shippable on Monday 07:30 that have 21 days or less left on Thursday 24 Dec 07:30 and were
     never picked.
   - Values at purchase cost: purchase order line value / quantity.
2. Allocation of today's scarce component (ship by Monday 14 Dec): the lines due by today that need a scarce
   component (scripts/reference_allocation.py). First come, first served is the baseline (placed date); A and B are
   the two options of the shortage issue in the app.

Usage: python scripts/measure.py data/crunchco   (needs pandas, numpy, scipy)
"""
import os
import random
import sys

import pandas as pd

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import reference_allocation as alloc  # noqa: E402

DATA = sys.argv[1] if len(sys.argv) > 1 else "data/crunchco"
NOW = alloc.NOW
LAST = pd.Timestamp("2026-12-24 07:30:00")
SHELF = alloc.MIN_SHELF
NO_SHELF = pd.Timedelta(0)  # not expired
RUNS = 30
LOT_1646 = "7c6c1fec"  # PART004, 93 units, expires Mon 4 Jan 2027 16:46: shippable on Monday 07:30 only


def read(name):
    return pd.read_csv(f"{DATA}/{name}")


inv, pol, bom = read("productInventory.csv"), read("purchaseOrderLines.csv"), read("BOM.csv")
so, sol, ssl = read("salesOrders.csv"), read("salesOrderLines.csv"), read("salesShipmentLines.csv")
cost = (pol.Value / pol.Quantity).groupby(pol.ProductId).first().to_dict()
recipe = {p: dict(zip(g.ItemId, g.Quantity)) for p, g in bom.groupby("ProductId")}

so["rsd"] = pd.to_datetime(so.RequestShipDate)
orders = so[so.Status.isin(["Open", "PartialShip"]) & (so.rsd <= LAST.normalize())]
lines = sol.merge(orders[["ID", "rsd", "PlacedDate"]].rename(columns={"ID": "OrderId"}), on="OrderId")
lines["residual"] = lines.Quantity - lines.ID.map(ssl.groupby("OrderLineId").Quantity.sum()).fillna(0)
lines = lines[lines.residual > 0].sort_values(["rsd", "PlacedDate", "OrderId", "lineNumber"])
LINES = [(r.rsd, r.residual, {c: q * r.residual for c, q in recipe[r.ProductId].items()})
         for r in lines.itertuples()]

inv["exp"] = pd.to_datetime(inv.ExpirationDate)
LOTS = [(r.ProductId, r.exp, r.Quantity, r.id) for r in inv[inv.Quantity > 0].itertuples()]
DAYS = list(pd.date_range(NOW, LAST, freq="D"))


def pick(rule, seed=0):
    """One run of the picking from Monday to Thursday 24 Dec under a rule."""
    rng = random.Random(seed)
    lots = {}
    for c, exp, qty, uid in LOTS:
        lots.setdefault(c, []).append({"exp": exp, "left": qty, "id": uid})
    served, baskets, short_units, expired_units, short_cost = set(), 0, 0, 0, 0.0
    for day in DAYS:
        for n, (rsd, residual, units) in enumerate(LINES):
            if n in served or rsd > day.normalize():
                continue
            plan = {}
            for c, q in units.items():
                usable = [lot for lot in lots.get(c, []) if lot["left"] > 0
                          and lot["exp"] - day > (NO_SHELF if rule == "FEFO, no 21 days" else SHELF)]
                if rule == "any shippable lot":
                    rng.shuffle(usable)
                else:
                    usable.sort(key=lambda lot: lot["exp"])
                take = []
                for lot in usable:
                    if q <= 0:
                        break
                    t = min(q, lot["left"])
                    take.append((lot, t))
                    q -= t
                if q > 0:
                    break
                plan[c] = take
            else:
                served.add(n)
                baskets += residual
                for c, take in plan.items():
                    for lot, t in take:
                        lot["left"] -= t
                        if lot["exp"] - day <= SHELF:
                            short_units += t
                            short_cost += t * cost[c]
                            expired_units += t if lot["exp"] <= day else 0
    lost = sum(lot["left"] * cost[c] for c, ls in lots.items() for lot in ls
               if lot["exp"] - NOW > SHELF and lot["exp"] - LAST <= SHELF)
    left_1646 = next(lot["left"] for lot in lots["PART004"] if lot["id"].startswith(LOT_1646))
    return {"baskets": baskets, "short": short_units, "expired": expired_units, "short_cost": short_cost,
            "lost": lost, "left_1646": left_1646}


def money(x):
    return f"${x:,.2f}"


plain, brief = pick("FEFO, no 21 days"), pick("BasketLoop")
anylot = [pick("any shippable lot", s) for s in range(RUNS)]
mean = {k: sum(r[k] for r in anylot) / RUNS for k in anylot[0]}
lo = {k: min(r[k] for r in anylot) for k in anylot[0]}
hi = {k: max(r[k] for r in anylot) for k in anylot[0]}

# Invariants of the rule of the app: nothing short-dated shipped, the 16:46 lot used on Monday.
assert brief["short"] == 0 and brief["left_1646"] == 0, brief
assert all(r["short"] == 0 for r in anylot)
assert plain["expired"] == 0, "a rule shipped an expired lot"

print(f"### Picking, Monday 14 to Thursday 24 Dec ({len(LINES)} open lines due by 24 Dec, stock of the snapshot)\n")
print("| Lot rule | Baskets shipped | Units shipped with 21 days or less left | Stock lost |")
print("|---|---:|---:|---:|")
print(f"| FEFO without the 21-day check (expired lots skipped) | {plain['baskets']:.0f} | {plain['short']:,.0f}, "
      f"{money(plain['short_cost'])} | {money(plain['lost'])} |")
print(f"| Any shippable lot (mean of {RUNS} runs) | {mean['baskets']:.1f} ({lo['baskets']:.0f}-{hi['baskets']:.0f}) "
      f"| 0 | {money(mean['lost'])} |")
print(f"| BasketLoop (earliest expiry first, more than 21 days left) | {brief['baskets']:.0f} | 0 | "
      f"{money(brief['lost'])} |")
print(f"\nWithout the 21-day check FEFO first ships the lots already under the line, so the lots with 21 to 31 days "
      f"left are not used in time and cross the line by 24 Dec: {money(plain['lost'] - brief['lost'])} more stock lost.")
print(f"The 93 gingerbread packs that cross the 21-day line on Monday at 16:46: used on Monday by BasketLoop; "
      f"{mean['left_1646']:.1f} left on average with any shippable lot; {plain['left_1646']:.0f} left with FEFO "
      f"without the 21-day check.\n")

lines_today, avail, need = alloc.scope(DATA, NOW.strftime("%Y-%m-%d"))
assert list(avail) == ["PART001"], avail  # today only the candy canes are scarce
print(f"### Allocation of today's candy canes ({len(lines_today)} lines due by Monday need them: "
      f"{need['PART001']} wanted, {avail['PART001']} shippable)\n")
print("| Rule | Baskets | Margin | Late baskets left out |")
print("|---|---:|---:|---:|")
res = {}
for name, label in (("FirstCome", "First come, first served (order date)"),
                    ("OldestFirst", "A: oldest requested ship date first"),
                    ("MostBaskets", "B: most baskets, then most margin")):
    i = alloc.impact(lines_today, alloc.POLICIES[name](lines_today, avail))
    res[name] = i
    print(f"| {label} | {i['baskets']} | {money(i['margin'])} | {i['late_left_out']} |")
fc, a, b = res["FirstCome"], res["OldestFirst"], res["MostBaskets"]
print(f"\nA against first come: {fc['late_left_out'] - a['late_left_out']} fewer late baskets left out, "
      f"{a['baskets'] - fc['baskets']} baskets and {money(a['margin'] - fc['margin'])} margin of difference. "
      f"B against A: {b['baskets'] - a['baskets']} more baskets, {money(b['margin'] - a['margin'])} more margin, "
      f"{b['late_left_out'] - a['late_left_out']} more late baskets left out.")
