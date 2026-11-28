"""Independent reference for the "lot at risk" decision (MondayBrief.Risk.Engine and MondayBrief.Reservations).

Definitions (same as the ObjectScript code):
- business clock Monday 2026-12-14 07:30; next pick one day later; a lot is shippable if it expires more than 21 days
  after the clock; it is "at risk" if it is shippable now but its pick-by time (expiration - 21 days) is before the
  next pick;
- "pick today" reserves the lot on open order lines (Open/PartialShip, quantity not shipped yet), oldest first
  (requested ship date, placed date, order id, line number), only for baskets that use no component in shortage for
  the backlog due by today; a line is skipped if its units do not fit in what is left of the lot.

Usage: python scripts/reference_lot_at_risk.py data/crunchco   (needs pandas)
"""
import sys

import pandas as pd

DATA = sys.argv[1] if len(sys.argv) > 1 else "data/crunchco"
NOW = pd.Timestamp("2026-12-14 07:30:00")
MIN_SHELF = pd.Timedelta(days=21)


def read(name):
    return pd.read_csv(f"{DATA}/{name}")


inv, pol, bom = read("productInventory.csv"), read("purchaseOrderLines.csv"), read("BOM.csv")
so, sol, ssl = read("salesOrders.csv"), read("salesOrderLines.csv"), read("salesShipmentLines.csv")
cost = (pol.Value / pol.Quantity).groupby(pol.ProductId).first()

inv["exp"] = pd.to_datetime(inv.ExpirationDate)
inv["pick_by"] = inv.exp - MIN_SHELF
shippable = inv[(inv.exp - NOW > MIN_SHELF) & (inv.Quantity > 0)]
at_risk = shippable[shippable.pick_by <= NOW + pd.Timedelta(days=1)]

so["rsd"] = pd.to_datetime(so.RequestShipDate)
lines = sol.merge(so[so.Status.isin(["Open", "PartialShip"])][["ID", "rsd", "PlacedDate"]].rename(columns={"ID": "OrderId"}), on="OrderId")
lines["residual"] = lines.Quantity - lines.ID.map(ssl.groupby("OrderLineId").Quantity.sum()).fillna(0)
lines = lines[lines.residual > 0].sort_values(["rsd", "PlacedDate", "OrderId", "lineNumber"])

# Components in shortage for the backlog due by today (shippable stock below what those lines need).
due = lines[lines.rsd <= NOW.normalize()].merge(bom[["ProductId", "ItemId", "Quantity"]].rename(columns={"Quantity": "per"}), on="ProductId")
need = (due.per * due.residual).groupby(due.ItemId).sum()
stock = shippable.groupby("ProductId").Quantity.sum()
scarce = {c for c in need.index if need[c] > stock.get(c, 0)}
blocked = set(bom[bom.ItemId.isin(scarce)].ProductId)
print(f"clock {NOW}: components in shortage for the backlog due today: {sorted(scarce)}; baskets left to the allocation: {sorted(blocked)}")

for _, lot in at_risk.iterrows():
    per = bom[bom.ItemId == lot.ProductId].set_index("ProductId").Quantity
    free, served = lot.Quantity, []
    for _, l in lines[lines.ProductId.isin(per.index) & ~lines.ProductId.isin(blocked)].iterrows():
        units = l.residual * per[l.ProductId]
        if free <= 0:
            break
        if units <= free:
            free -= units
            served.append((l.ProductId, l.residual, units, l.rsd.date()))
    s = pd.DataFrame(served, columns=["basket", "baskets", "units", "due"])
    print(f"lot {lot.id} {lot.ProductId} {lot.Quantity:.0f} units, pick by {lot.pick_by}, value {lot.Quantity * cost[lot.ProductId]:.2f}")
    print(f"  pick today: {len(s)} lines, {s.baskets.sum():.0f} baskets, {s.units.sum():.0f} units, due {s.due.min()} to {s.due.max()}, "
          f"by basket {s.groupby('basket').baskets.sum().astype(int).to_dict()}, left in lot {free:.0f}")
