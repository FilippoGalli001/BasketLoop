"""Independent reference for the warehouse dashboard (task 4): the numbers the IRIS BI dashboard and the Brief show.

Definitions (same as the cubes BLInventoryCube, BLOrderCube, BLRevenueCube and the KPIs in BasketLoop.Setup.Kpis):
- business clock Monday 2026-12-14 07:30; a lot is Expired if its expiration is before the clock, Under21Days if it
  expires within 21 days, Shippable otherwise, Empty if its quantity is 0; stock value = quantity x unit cost
  (purchase order line value / quantity, first line of the component);
- % expiring inventory = value of Under21Days lots / value of all lots;
- a sales order is late if it is Open or PartialShip, has units still to ship (per line, ordered quantity minus the
  shipped quantity of its shipment lines, never below zero) and its requested ship date is before the business date;
  days late = business date - requested ship date; the orders that still say Open or PartialShip with every line
  shipped are printed apart (not late);
- revenue = shipped quantity x unit price of the order line (line value / line quantity), every sales shipment line;
- supplier on time: delivered supply shipments whose delivery date is not after the committed (or requested) date.

Usage: python scripts/reference_dashboard.py data/crunchco   (needs pandas)
"""
import sys

import pandas as pd

DATA = sys.argv[1] if len(sys.argv) > 1 else "data/crunchco"
NOW = pd.Timestamp("2026-12-14 07:30:00")
TODAY = NOW.normalize()


def read(name):
    return pd.read_csv(f"{DATA}/{name}")


inv, pol, products = read("productInventory.csv"), read("purchaseOrderLines.csv"), read("products.csv").set_index("ID")
so, sol, ssl, ss = read("salesOrders.csv"), read("salesOrderLines.csv"), read("salesShipmentLines.csv"), read("supplyShipments.csv")

cost = (pol.Value / pol.Quantity).groupby(pol.ProductId).first()
inv["exp"] = pd.to_datetime(inv.ExpirationDate)
inv["value"] = inv.Quantity * inv.ProductId.map(cost)
left = inv.exp - NOW
inv["status"] = "Shippable"
inv.loc[left <= pd.Timedelta(days=21), "status"] = "Under21Days"
inv.loc[left <= pd.Timedelta(0), "status"] = "Expired"
inv.loc[inv.Quantity <= 0, "status"] = "Empty"
by = inv.groupby("status").agg(lots=("id", "size"), value=("value", "sum"))
total = inv.value.sum()
print("inventory by shelf status:", {k: (int(r.lots), round(r.value, 2)) for k, r in by.iterrows()}, f"total {total:,.2f}")
print(f"% expiring inventory (under 21 days, by value): {by.loc['Under21Days', 'value'] / total:.1%}")

so["rsd"] = pd.to_datetime(so.RequestShipDate)
shipped = ssl.groupby("OrderLineId").Quantity.sum()
sol["left"] = (sol.Quantity - sol.ID.map(shipped).fillna(0)).clip(lower=0)
so["left"] = so.ID.map(sol.groupby("OrderId").left.sum()).fillna(0)
late = so[so.Status.isin(["Open", "PartialShip"]) & (so.left > 0) & (so.rsd < TODAY)].copy()
late["days"] = (TODAY - late.rsd.dt.normalize()).dt.days
buckets = pd.cut(late.days, [0, 3, 7, 10_000], labels=["1-3 days", "4-7 days", "8+ days"])
print(f"late sales orders: {len(late)}, order value {late.OrderValue.sum():,.2f};",
      late.groupby(buckets, observed=False).size().to_dict())
shipped_all = so[so.Status.isin(["Open", "PartialShip"]) & (so.left <= 0) & (so.rsd < TODAY)]
print(f"not counted as late: {len(shipped_all)} orders past their requested ship date with nothing left to ship",
      so.loc[shipped_all.index].Status.value_counts().to_dict())

price = (sol.Value / sol.Quantity).where(sol.Quantity > 0)
ssl["revenue"] = ssl.Quantity * ssl.OrderLineId.map(price.groupby(sol.ID).first())
rev = ssl.groupby("ProductId").revenue.sum().sort_values(ascending=False)
print(f"revenue (shipped x price): total {rev.sum():,.2f};",
      {f"{p} {products.loc[p, 'Name']}": round(v, 2) for p, v in rev.items()})

d = ss[ss.Status == "Delivered"].copy()
for c in ("DeliveryDate", "CommittedDeliveryDate", "RequestedDeliveryDate"):
    d[c] = pd.to_datetime(d[c])
d["onCommitted"] = d.DeliveryDate <= d.CommittedDeliveryDate
d["onRequested"] = d.DeliveryDate <= d.RequestedDeliveryDate
t = d.groupby("SupplierId")[["onCommitted", "onRequested"]].mean()
print("supplier on time (vs committed, vs requested):", {k: (f"{r.onCommitted:.0%}", f"{r.onRequested:.0%}") for k, r in t.iterrows()},
      f"all {d.onCommitted.mean():.0%} / {d.onRequested.mean():.0%}")
late = int((~d.onCommitted).sum())
print(f"supplier late deliveries vs committed (KPI SupplierLateVsCommitted): {late} of {len(d)} delivered, "
      f"{100 * late / len(d):.1f}%")
