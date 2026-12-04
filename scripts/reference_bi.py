"""Independent reference for the external BI views (MondayBrief.Setup.BI, Metabase dashboard "Inbound: who to call").

Definitions (same as the SQL views, on the CSVs of the dataset as installed, before any decision in the Brief):
- data snapshot = the last delivery date of the dataset (Friday 2026-12-11 09:00); no system date is used;
- late truck = supply shipment not delivered, and past its ETA (ETA before the snapshot) or expected late (ETA after the
  requested delivery date); lateness = Both / Past ETA only / Expected late only, disjoint, one per truck;
- days past ETA = (snapshot - ETA) in days; days after requested = (ETA - requested) in days;
- supplier record: over its delivered shipments, % that arrived after the committed date and after the requested date;
- call first: trucks not delivered carrying the component short today. Candy canes (PART001), 63 short at Monday
  2026-12-14 07:30, come from scripts/reference_dock.py; the nearest truck is d9882c88 (same script).

Usage: python scripts/reference_bi.py data/crunchco   (needs pandas)
"""
import sys

import pandas as pd

DATA = sys.argv[1] if len(sys.argv) > 1 else "data/crunchco"
SHORT_TODAY = "PART001"

ss = pd.read_csv(f"{DATA}/supplyShipments.csv")
sl = pd.read_csv(f"{DATA}/supplyShipmentLines.csv")
sup = pd.read_csv(f"{DATA}/suppliers.csv").set_index("ID").Name
for c in ("ETA", "DeliveryDate", "RequestedDeliveryDate", "CommittedDeliveryDate"):
    ss[c] = pd.to_datetime(ss[c])
snapshot = ss.DeliveryDate.max()
print(f"data snapshot (last delivery): {snapshot}")

open_ = ss[ss.DeliveryDate.isna()].copy()
past = open_.ETA < snapshot
expected = open_.ETA > open_.RequestedDeliveryDate
open_["lateness"] = None
open_.loc[past & expected, "lateness"] = "Both"
open_.loc[past & ~expected, "lateness"] = "Past ETA only"
open_.loc[~past & expected, "lateness"] = "Expected late only"
late = open_[open_.lateness.notna()].copy()
print(f"not delivered: {len(open_)}; late trucks: {len(late)}; "
      f"by lateness: {late.lateness.value_counts().sort_index().to_dict()}")
print(f"past ETA: {int(past.sum())}, expected late: {int(expected.sum())} (both counted once above)")
late["supplier"] = late.SupplierId.map(sup)
print("late trucks by supplier and lateness:")
print(late.groupby(["supplier", "lateness"]).size().unstack(fill_value=0).to_string())
print("late trucks by supplier:", late.groupby("supplier").size().to_dict())
print(f"lines of late trucks (rows of LateInbound): {len(late.merge(sl, left_on='ID', right_on='ShipmentId'))}")
t = late[late.ID.str.startswith("d9882c88")].iloc[0]
print(f"d9882c88: {t.supplier}, {t.lateness}, days past ETA {(snapshot - t.ETA) / pd.Timedelta(days=1):.1f}")

carry = open_.merge(sl[sl.ProductId == SHORT_TODAY], left_on="ID", right_on="ShipmentId")
carry = carry.groupby("ShipmentId").agg(eta=("ETA", "first"), units=("Quantity", "sum"))
carry = carry.sort_values(["eta", "units"], ascending=[True, False])
print(f"trucks not delivered carrying {SHORT_TODAY}: {len(carry)}; units {int(carry.units.sum())}")
print("  ", [(i[:8], str(r.eta.date()), int(r.units)) for i, r in carry.iterrows()])

done = ss[ss.DeliveryDate.notna()].copy()
done["vsPromised"] = done.DeliveryDate > done.CommittedDeliveryDate
done["vsRequested"] = done.DeliveryDate > done.RequestedDeliveryDate
card = done.groupby("SupplierId").agg(delivered=("ID", "size"), vsPromised=("vsPromised", "mean"),
                                      vsRequested=("vsRequested", "mean"))
print("supplier record (delivered, % late vs promised, % late vs requested):")
for s, r in card.iterrows():
    print(f"  {sup[s]}: {r.delivered}, {100 * r.vsPromised:.1f}, {100 * r.vsRequested:.1f}")
