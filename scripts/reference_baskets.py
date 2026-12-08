"""Independent reference for the baskets view (BasketLoop.Baskets, GET /api/basketloop/v1/baskets), from the CSVs.

Definitions (same as the ObjectScript code), on Monday 2026-12-14 07:30 after Reset demo (no reservation yet):
- due by today: lines of orders Open or PartialShip with RequestShipDate up to 2026-12-14 23:59:59; residual = line
  quantity minus quantity already shipped; only lines with residual > 0;
- free: units of lots that expire more than 21 days after the clock (quantity > 0);
- need: units the due lines still need (BOM quantity x residual); a component is short if need > free;
- a basket is short if it uses a short component, ready if it has due lines and no short component;
- margin of a basket: list price (max line value / quantity) minus BOM quantity x component unit cost;
- on hand: units of every lot with quantity at LOC-WARE-001, expired too; band against inventoryThresholds.csv
  (below LowerThreshold, above UpperThreshold, else within);
- overdue trucks: supply shipments not Delivered with ETA before the clock that carry the component; nearest by
  expected arrival = max(clock, ETA) + the supplier's typical delay (80th percentile, nearest rank, of delivery date -
  ETA over its delivered shipments), then ETA, then most units, then shipment id.

Usage: python scripts/reference_baskets.py data/crunchco [--json]   (needs pandas)
"""
import json
import math
import sys

import pandas as pd

DATA = sys.argv[1] if len(sys.argv) > 1 and not sys.argv[1].startswith("--") else "data/crunchco"
NOW = pd.Timestamp("2026-12-14 07:30:00")
TODAY_END = NOW.normalize() + pd.Timedelta(hours=23, minutes=59, seconds=59)
MIN_SHELF = pd.Timedelta(days=21)
SITE = "LOC-WARE-001"


def read(name):
    return pd.read_csv(f"{DATA}/{name}")


inv, bom, pol, prod = read("productInventory.csv"), read("BOM.csv"), read("purchaseOrderLines.csv"), read("products.csv")
so, sol, ssl = read("salesOrders.csv"), read("salesOrderLines.csv"), read("salesShipmentLines.csv")
ss, sl, thr = read("supplyShipments.csv"), read("supplyShipmentLines.csv"), read("inventoryThresholds.csv")
name = prod.set_index(prod.columns[0])[prod.columns[1]]

inv["exp"] = pd.to_datetime(inv.ExpirationDate)
free = inv[(inv.exp - NOW > MIN_SHELF) & (inv.Quantity > 0)].groupby("ProductId").Quantity.sum()
on_hand = inv[(inv.LocationId == SITE) & (inv.Quantity > 0)].groupby("ProductId").Quantity.sum()

so["rsd"] = pd.to_datetime(so.RequestShipDate)
orders = so[so.Status.isin(["Open", "PartialShip"]) & (so.rsd <= TODAY_END)]
lines = sol.merge(orders[["ID"]].rename(columns={"ID": "OrderId"}), on="OrderId")
lines["residual"] = lines.Quantity - lines.ID.map(ssl.groupby("OrderLineId").Quantity.sum()).fillna(0)
lines = lines[lines.residual > 0]
exploded = lines.merge(bom[["ProductId", "ItemId", "Quantity"]].rename(columns={"Quantity": "per"}), on="ProductId")
need = (exploded.per * exploded.residual).groupby(exploded.ItemId).sum()
short = sorted(c for c in need.index if need[c] > free.get(c, 0))

cost = (pol.Value / pol.Quantity).groupby(pol.ProductId).first()
price = (sol.Value / sol.Quantity).groupby(sol.ProductId).max()
margin = price - (bom.Quantity * bom.ItemId.map(cost)).groupby(bom.ProductId).sum()

ss["ETA"], ss["DeliveryDate"] = pd.to_datetime(ss.ETA), pd.to_datetime(ss.DeliveryDate)
p80 = {}
for sup, g in ss[ss.Status == "Delivered"].groupby("SupplierId"):
    d = sorted((g.DeliveryDate - g.ETA).tolist())
    p80[sup] = d[math.ceil(0.8 * len(d)) - 1]
late = ss[(ss.Status != "Delivered") & (ss.ETA < NOW)]
carried = sl.groupby(["ShipmentId", "ProductId"]).Quantity.sum().reset_index()
late = late.merge(carried, left_on="ID", right_on="ShipmentId")
late["expected"] = late.ETA.where(late.ETA > NOW, NOW) + late.SupplierId.map(p80)
late["neg_units"] = -late.Quantity

baskets, totals = [], {"baskets": 0, "dueUnits": 0, "dueLines": 0, "shortUnits": 0, "shortLines": 0, "readyUnits": 0,
                       "short": short}
for b, g in bom.groupby("ProductId"):
    mine = lines[lines.ProductId == b]
    units, count = int(mine.residual.sum()), len(mine)
    uses = sorted(c for c in g.ItemId if c in short)
    status = "nothing due" if units == 0 else ("short" if uses else "ready")
    baskets.append({"id": b, "name": name[b], "margin": round(float(margin[b]), 2), "dueUnits": units, "dueLines": count,
                    "status": status, "short": uses})
    totals["baskets"] += 1
    totals["dueUnits"] += units
    totals["dueLines"] += count
    if status == "short":
        totals["shortUnits"] += units
        totals["shortLines"] += count
    else:
        totals["readyUnits"] += units

components = []
band = thr[thr.LocationId == SITE].set_index("ProductId")
for c in sorted(bom.ItemId.unique()):
    row = {"id": c, "name": name[c], "free": int(free.get(c, 0)), "need": int(need.get(c, 0)), "short": c in short,
           "onHand": int(on_hand.get(c, 0))}
    if c in band.index:
        lo, up = int(band.LowerThreshold[c]), int(band.UpperThreshold[c])
        row.update(lower=lo, upper=up, band="below" if row["onHand"] < lo else ("above" if row["onHand"] > up else "within"))
    t = late[late.ProductId == c].sort_values(["expected", "ETA", "neg_units", "ID"])
    row.update(trucks=len(t), truckUnits=int(t.Quantity.sum()))
    if len(t):
        f = t.iloc[0]
        row["nextTruck"] = {"shipmentId": f.ID, "supplierId": f.SupplierId, "eta": str(f.ETA), "expected": str(f.expected),
                            "units": int(f.Quantity)}
    components.append(row)

result = {"referenceTime": str(NOW), "dueBy": str(NOW.date()), "totals": totals, "baskets": baskets, "components": components}
if "--json" in sys.argv:
    print(json.dumps(result))
else:
    print(f"clock {NOW}, due by {NOW.date()}: {totals}")
    for b in baskets:
        print(f"  {b['id']} {b['name']}: {b['dueUnits']} due on {b['dueLines']} lines, {b['status']}"
              f"{' (' + ', '.join(b['short']) + ')' if b['short'] else ''}, margin ${b['margin']:.2f}")
    for c in components:
        nt = c.get("nextTruck")
        print(f"  {c['id']} {c['name']}: free {c['free']}, need {c['need']}{' SHORT' if c['short'] else ''}; on hand "
              f"{c['onHand']} ({c.get('band')} {c.get('lower')}-{c.get('upper')}); overdue trucks {c['trucks']} "
              f"({c['truckUnits']} units){', nearest ' + nt['shipmentId'][:8] + ' expected ' + nt['expected'] if nt else ''}")
