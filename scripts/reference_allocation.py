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
FirstCome is a baseline for scripts/measure.py, not a rule of the app: first come, first served, that is lines by
placed date, order id, line number, with the same "all scarce components fit" test.

Usage: python scripts/reference_allocation.py data/crunchco [ship-by date]   (needs pandas, numpy, scipy)
"""
import sys

import numpy as np
import pandas as pd
from scipy.optimize import Bounds, LinearConstraint, milp

NOW = pd.Timestamp("2026-12-14 07:30:00")
MIN_SHELF = pd.Timedelta(days=21)


def prices(data):
    """Unit purchase cost of each component, list price and margin of each basket."""
    pol, sol, bom = (pd.read_csv(f"{data}/{n}") for n in ("purchaseOrderLines.csv", "salesOrderLines.csv", "BOM.csv"))
    cost = (pol.Value / pol.Quantity).groupby(pol.ProductId).first()
    price = (sol.Value / sol.Quantity).groupby(sol.ProductId).max()
    margin = price - (bom.Quantity * bom.ItemId.map(cost)).groupby(bom.ProductId).sum()
    return cost, price, margin


def scope(data, ship_by):
    """Lines in scope (oldest first, one column of units per scarce component), shippable units and total need of
    each scarce component."""
    def read(name):
        return pd.read_csv(f"{data}/{name}")

    inv, bom = read("productInventory.csv"), read("BOM.csv")
    so, sol, ssl = read("salesOrders.csv"), read("salesOrderLines.csv"), read("salesShipmentLines.csv")

    cost, price, margin = prices(data)

    inv["exp"] = pd.to_datetime(inv.ExpirationDate)
    stock = inv[(inv.exp - NOW > MIN_SHELF) & (inv.Quantity > 0)].groupby("ProductId").Quantity.sum()

    so["rsd"] = pd.to_datetime(so.RequestShipDate)
    orders = so[so.Status.isin(["Open", "PartialShip"]) & (so.rsd <= pd.Timestamp(ship_by))]
    lines = sol.merge(orders[["ID", "rsd", "PlacedDate"]].rename(columns={"ID": "OrderId"}), on="OrderId")
    lines["residual"] = lines.Quantity - lines.ID.map(ssl.groupby("OrderLineId").Quantity.sum()).fillna(0)
    lines = lines[lines.residual > 0]

    need = lines.merge(bom[["ProductId", "ItemId", "Quantity"]].rename(columns={"Quantity": "per"}), on="ProductId")
    need["units"] = need.per * need.residual
    total_need = need.groupby("ItemId").units.sum()
    scarce = [c for c in total_need.index if total_need[c] > stock.get(c, 0)]
    avail = {c: int(stock.get(c, 0)) for c in scarce}

    use = need[need.ItemId.isin(scarce)].pivot_table(index="ID", columns="ItemId", values="units", aggfunc="sum")
    lines = lines.set_index("ID").join(use, how="inner").reset_index()
    for c in scarce:
        lines[c] = lines[c].fillna(0)
    lines["m"] = lines.ProductId.map(margin)
    lines = lines.sort_values(["rsd", "PlacedDate", "OrderId", "lineNumber"]).reset_index(drop=True)
    return lines, avail, {c: int(total_need[c]) for c in scarce}


def _greedy(lines, avail, order):
    left, served = dict(avail), []
    for i, r in lines.loc[order].iterrows():
        if all(r[c] <= left[c] for c in avail):
            for c in avail:
                left[c] -= r[c]
            served.append(i)
    return lines.loc[served]


def first_come(lines, avail):
    return _greedy(lines, avail, lines.sort_values(["PlacedDate", "OrderId", "lineNumber"]).index)


def oldest_first(lines, avail):
    return _greedy(lines, avail, lines.index)


def most_baskets(lines, avail):
    scarce = list(avail)
    a = np.vstack([lines[c].values for c in scarce])
    res = milp(-(lines.residual * 1e7 + lines.m * 100 * lines.residual).values,
               constraints=LinearConstraint(a, -np.inf, [avail[c] for c in scarce]),
               integrality=np.ones(len(lines)), bounds=Bounds(0, 1))
    counts = pd.Series(np.round(res.x), index=lines.index).groupby(lines.ProductId).sum().astype(int)
    return pd.concat([g.head(counts[p]) for p, g in lines.groupby("ProductId", sort=False)])


POLICIES = {"FirstCome": first_come, "OldestFirst": oldest_first, "MostBaskets": most_baskets}


def impact(lines, served):
    """Baskets served, their margin, late baskets left out, baskets served by type."""
    out = lines[~lines.ID.isin(served.ID)]
    return {"baskets": int(served.residual.sum()), "margin": round(float((served.m * served.residual).sum()), 2),
            "late_left_out": int(out[out.rsd < NOW.normalize()].residual.sum()),
            "by_basket": served.groupby("ProductId").residual.sum().astype(int).to_dict()}


if __name__ == "__main__":
    data = sys.argv[1] if len(sys.argv) > 1 else "data/crunchco"
    ship_by = sys.argv[2] if len(sys.argv) > 2 else "2026-12-24"
    cost, price, margin = prices(data)
    print(f"unit purchase cost of the {len(cost)} components: ${cost.min():.2f} to ${cost.max():.2f}; list price of the "
          f"{len(price)} baskets: ${price.min():.2f} to ${price.max():.2f}")
    print("margin per basket:", {p: round(float(m), 2) for p, m in margin.sort_values().items()})
    lines, avail, need = scope(data, ship_by)
    print(f"clock {NOW}, ship by {ship_by}: {len(lines)} lines in scope, scarce {avail}, need {need}")
    for name, policy in POLICIES.items():
        i = impact(lines, policy(lines, avail))
        print(f"{name:12s} baskets {i['baskets']:4d}  margin {i['margin']:9.2f}  "
              f"late baskets left out {i['late_left_out']:3d}  by basket {i['by_basket']}")
