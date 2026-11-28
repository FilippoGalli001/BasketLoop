"""Independent reference for the scarce-component allocation (MondayBrief.SAM.Allocation), computed from the CSVs.

Definitions (same as the ObjectScript rules):
- business clock: Monday 2026-12-14 07:30; a lot is shippable if it expires more than 21 days after the clock;
- perimeter: sales orders Open or PartialShip with RequestShipDate <= ship-by date; residual = line quantity minus
  quantity already shipped; only lines with residual > 0;
- scarce component: shippable units below what the perimeter still needs; a line is in scope if its basket uses one;
- margin of a basket: list price (max line value / quantity) minus BOM quantity x component unit cost
  (purchase order line value / quantity);
- "late": requested ship date before the business date.
Policies: OldestFirst (lines by requested ship date, placed date, order id, line number; a line is served only if all
its scarce components fit) and MostBaskets (exact optimum by MILP: most baskets, then most margin; then the oldest
lines of each basket). The ObjectScript rules use dynamic programming instead, so the two methods check each other.

Usage: python scripts/reference_allocation.py data/crunchco [ship-by date]   (needs pandas, numpy, scipy)
"""
import sys

import numpy as np
import pandas as pd
from scipy.optimize import Bounds, LinearConstraint, milp

DATA = sys.argv[1] if len(sys.argv) > 1 else "data/crunchco"
SHIP_BY = pd.Timestamp(sys.argv[2] if len(sys.argv) > 2 else "2026-12-24")
NOW = pd.Timestamp("2026-12-14 07:30:00")
MIN_SHELF = pd.Timedelta(days=21)


def read(name):
    return pd.read_csv(f"{DATA}/{name}")


inv, pol, bom = read("productInventory.csv"), read("purchaseOrderLines.csv"), read("BOM.csv")
so, sol, ssl = read("salesOrders.csv"), read("salesOrderLines.csv"), read("salesShipmentLines.csv")

cost = (pol.Value / pol.Quantity).groupby(pol.ProductId).first()
price = (sol.Value / sol.Quantity).groupby(sol.ProductId).max()
margin = price - (bom.Quantity * bom.ItemId.map(cost)).groupby(bom.ProductId).sum()

inv["exp"] = pd.to_datetime(inv.ExpirationDate)
stock = inv[(inv.exp - NOW > MIN_SHELF) & (inv.Quantity > 0)].groupby("ProductId").Quantity.sum()

so["rsd"] = pd.to_datetime(so.RequestShipDate)
orders = so[so.Status.isin(["Open", "PartialShip"]) & (so.rsd <= SHIP_BY)]
lines = sol.merge(orders[["ID", "rsd", "PlacedDate"]].rename(columns={"ID": "OrderId"}), on="OrderId")
lines["residual"] = lines.Quantity - lines.ID.map(ssl.groupby("OrderLineId").Quantity.sum()).fillna(0)
lines = lines[lines.residual > 0]

need = lines.merge(bom[["ProductId", "ItemId", "Quantity"]].rename(columns={"Quantity": "per"}), on="ProductId")
need["units"] = need.per * need.residual
total_need = need.groupby("ItemId").units.sum()
scarce = [c for c in total_need.index if total_need[c] > stock.get(c, 0)]
avail = {c: int(stock.get(c, 0)) for c in scarce}

use = need[need.ItemId.isin(scarce)].pivot_table(index="ID", columns="ItemId", values="units", aggfunc="sum")
L = lines.set_index("ID").join(use, how="inner").reset_index()
for c in scarce:
    L[c] = L[c].fillna(0)
L["m"] = L.ProductId.map(margin)
L = L.sort_values(["rsd", "PlacedDate", "OrderId", "lineNumber"]).reset_index(drop=True)


def report(name, served):
    out = L[~L.ID.isin(served.ID)]
    late = out[out.rsd < NOW.normalize()].residual.sum()
    print(f"{name:12s} baskets {served.residual.sum():4.0f}  margin {(served.m * served.residual).sum():9.2f}  "
          f"late baskets left out {late:3.0f}  by basket {served.groupby('ProductId').residual.sum().astype(int).to_dict()}")


print(f"clock {NOW}, ship by {SHIP_BY.date()}: {len(L)} lines in scope, scarce {avail}, need "
      f"{ {c: int(total_need[c]) for c in scarce} }")

left, served = dict(avail), []
for i, r in L.iterrows():
    if all(r[c] <= left[c] for c in scarce):
        for c in scarce:
            left[c] -= r[c]
        served.append(i)
report("OldestFirst", L.loc[served])

A = np.vstack([L[c].values for c in scarce])
res = milp(-(L.residual * 1e7 + L.m * 100 * L.residual).values,
           constraints=LinearConstraint(A, -np.inf, [avail[c] for c in scarce]),
           integrality=np.ones(len(L)), bounds=Bounds(0, 1))
counts = pd.Series(np.round(res.x), index=L.index).groupby(L.ProductId).sum().astype(int)
report("MostBaskets", pd.concat([g.head(counts[p]) for p, g in L.groupby("ProductId", sort=False)]))
