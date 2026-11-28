"""Independent reference for the shortage of today and the dock check-in (MondayBrief.Risk.Engine, MondayBrief.Inbound).

Definitions (same as the ObjectScript code):
- business clock Monday 2026-12-14 07:30; a lot is shippable if it expires more than 21 days after the clock;
- backlog of today: lines of orders Open or PartialShip with requested ship date up to today, quantity not shipped yet;
- a component is short today if that backlog needs more units than its shippable stock;
- a truck is overdue if it is not delivered and its ETA is before the clock; expected arrival = max(clock, ETA) + the
  supplier's typical delay (80th percentile, nearest rank, of delivery date - ETA over its delivered shipments);
- nearest truck for a component: earliest expected arrival, then earliest ETA, then most units of the component, then id;
- a confirmed truck becomes one lot per shipment line, expiring on the latest expiration date of the lots of that
  component in stock (declared assumption: the shipment lines carry no expiration date);
- the shortage still needs a decision only if some line of the backlog can be served whole from the free stock.

Usage: python scripts/reference_dock.py data/crunchco   (needs pandas, numpy, scipy)
"""
import math
import sys

import numpy as np
import pandas as pd
from scipy.optimize import Bounds, LinearConstraint, milp

DATA = sys.argv[1] if len(sys.argv) > 1 else "data/crunchco"
NOW = pd.Timestamp("2026-12-14 07:30:00")
TODAY_END = NOW.normalize() + pd.Timedelta(hours=23, minutes=59, seconds=59)
MIN_SHELF = pd.Timedelta(days=21)


def read(name):
    return pd.read_csv(f"{DATA}/{name}")


inv, bom, pol = read("productInventory.csv"), read("BOM.csv"), read("purchaseOrderLines.csv")
so, sol, ssl = read("salesOrders.csv"), read("salesOrderLines.csv"), read("salesShipmentLines.csv")
ss, sl = read("supplyShipments.csv"), read("supplyShipmentLines.csv")

inv["exp"] = pd.to_datetime(inv.ExpirationDate)
stock = inv[(inv.exp - NOW > MIN_SHELF) & (inv.Quantity > 0)].groupby("ProductId").Quantity.sum()

so["rsd"] = pd.to_datetime(so.RequestShipDate)
orders = so[so.Status.isin(["Open", "PartialShip"]) & (so.rsd <= TODAY_END)]
lines = sol.merge(orders[["ID", "rsd", "PlacedDate"]].rename(columns={"ID": "OrderId"}), on="OrderId")
lines["residual"] = lines.Quantity - lines.ID.map(ssl.groupby("OrderLineId").Quantity.sum()).fillna(0)
lines = lines[lines.residual > 0].sort_values(["rsd", "PlacedDate", "OrderId", "lineNumber"]).reset_index(drop=True)
per = bom.set_index(["ProductId", "ItemId"]).Quantity
need = lines.merge(bom[["ProductId", "ItemId", "Quantity"]].rename(columns={"Quantity": "per"}), on="ProductId")
need = (need.per * need.residual).groupby(need.ItemId).sum()
short = {c: (int(need[c]), int(stock.get(c, 0))) for c in need.index if need[c] > stock.get(c, 0)}
print(f"clock {NOW}: backlog due today {len(lines)} lines; short today (need, shippable): {short}")

# Typical delay per supplier: 80th percentile (nearest rank) of delivery date - ETA, delivered shipments.
ss["ETA"], ss["DeliveryDate"] = pd.to_datetime(ss.ETA), pd.to_datetime(ss.DeliveryDate)
done = ss[ss.Status == "Delivered"]
p80 = {}
for sup, g in done.groupby("SupplierId"):
    d = sorted((g.DeliveryDate - g.ETA).tolist())
    p80[sup] = d[math.ceil(0.8 * len(d)) - 1]
print("typical delay (p80) per supplier:", {k: str(v) for k, v in p80.items()})

transit = ss[ss.Status != "Delivered"].merge(sl[["ShipmentId", "ProductId", "Quantity"]], left_on="ID", right_on="ShipmentId")
transit["expected"] = transit.ETA.where(transit.ETA > NOW, NOW) + transit.SupplierId.map(p80)
latest_exp = inv[inv.Quantity > 0].groupby("ProductId").exp.max()

for comp, (n, s) in short.items():
    t = transit[(transit.ProductId == comp) & (transit.ETA < NOW)].copy()
    t["neg_units"] = -t.Quantity
    t = t.sort_values(["expected", "ETA", "neg_units", "ID"])
    print(f"\n{comp}: short by {n - s} for the backlog due today; overdue trucks carrying it: {len(t)}, "
          f"{int(t.Quantity.sum())} units")
    for _, r in t.iterrows():
        print(f"  {r.ID[:8]} {r.SupplierId} ETA {r.ETA} expected {r.expected} units {r.Quantity}")
    first = t.iloc[0]
    days_late = (NOW - first.ETA).days
    print(f"  nearest truck: {first.ID} ({first.SupplierId}, {first.Quantity} units, {days_late} days past ETA, "
          f"expected {first.expected})")
    print("  lots it creates when confirmed (expiration = latest of the lots in stock):")
    for _, r in sl[sl.ShipmentId == first.ID].iterrows():
        e = latest_exp.get(r.ProductId)
        print(f"    {r.ProductId} {r.Quantity} units, expires {e} ({(e - NOW).days} days of shelf life)")
    after = s + int(first.Quantity)
    print(f"  flow (a), truck confirmed before the allocation: shippable {after} vs need {n} -> "
          f"{'still short' if after < n else 'no shortage, the issue closes as no longer valid'}")

# Flow (b): Sam decides the allocation without a confirmed truck (only the components short today are allocated).
scarce = list(short)
avail = {c: short[c][1] for c in scarce}
L = lines[lines.ProductId.isin({p for p, c in per.index if c in scarce})].reset_index(drop=True)
for c in scarce:
    L[c] = [per.get((p, c), 0) * q for p, q in zip(L.ProductId, L.residual)]
cost = (pol.Value / pol.Quantity).groupby(pol.ProductId).first()
price = (sol.Value / sol.Quantity).groupby(sol.ProductId).max()
margin = price - (bom.Quantity * bom.ItemId.map(cost)).groupby(bom.ProductId).sum()
L["m"] = L.ProductId.map(margin)

left, oldest = dict(avail), []
for i, r in L.iterrows():
    if all(r[c] <= left[c] for c in scarce):
        for c in scarce:
            left[c] -= r[c]
        oldest.append(i)
A = np.vstack([L[c].values for c in scarce])
res = milp(-(L.residual * 1e7 + L.m * 100 * L.residual).values,
           constraints=LinearConstraint(A, -np.inf, [avail[c] for c in scarce]),
           integrality=np.ones(len(L)), bounds=Bounds(0, 1))
counts = pd.Series(np.round(res.x), index=L.index).groupby(L.ProductId).sum().astype(int)
most = pd.concat([g.head(counts[p]) for p, g in L.groupby("ProductId", sort=False)]).index

for name, served in (("OldestFirst (and option C)", oldest), ("MostBaskets", list(most))):
    S, rest = L.loc[served], L.drop(index=served)
    print(f"\nflow (b), {name}: {len(S)} lines, {int(S.residual.sum())} baskets reserved")
    for c in scarce:
        used, free = int(S[c].sum()), avail[c] - int(S[c].sum())
        smallest = int(rest[c][rest[c] > 0].min()) if (rest[c] > 0).any() else 0
        decidable = any(all(r[k] <= avail[k] - int(S[k].sum()) for k in scarce) for _, r in rest.iterrows())
        print(f"  {c}: reserved {used}, free {free}, still needed {int(rest[c].sum())} for {int(rest.residual.sum())} "
              f"baskets; smallest remaining line needs {smallest}; another decision possible: {decidable}")
