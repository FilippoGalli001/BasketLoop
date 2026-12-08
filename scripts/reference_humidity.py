"""Independent reference for the humidity risk (BasketLoop.Weather, BasketLoop.Risk.Engine).

Definitions (same as the ObjectScript code):
- outdoor weather: data/weather/harrisburg-2026-11-20.json, hourly Open-Meteo data for the warehouse coordinates
  (Harrisburg, PA), replayed so that its first day is the business date (Fri 20 Nov 00:00 -> Mon 14 Dec 00:00);
- a storage zone is a mix of indoor air (18 C, 40% RH, heated warehouse in winter) and outdoor air, in the share given by
  data/basketloop/storageZones.csv: vapour pressure and temperature are mixed, then RH = e / es(T) (Magnus, WMO);
- thresholds from the GCCA storage manual for candy: watching above 50% RH, warning above 60% RH;
- a zone is at risk when its RH goes above 60% in the next 72 hours after the business clock and it holds sensitive
  stock: shippable lots (more than 21 days of shelf life) of every component except packaging, stored in the zone
  given by data/basketloop/componentZones.csv.

Usage: python scripts/reference_humidity.py data [--json]   (needs pandas; --json: one summary per zone, for
tests/e2e/humidity.sh)
"""
import json
import math
import sys

import pandas as pd

DATA = sys.argv[1] if len(sys.argv) > 1 and not sys.argv[1].startswith("--") else "data"
JSON = "--json" in sys.argv
summary = {}
NOW = pd.Timestamp("2026-12-14 07:30:00")
T_IN, RH_IN, WATCH, WARN = 18.0, 40.0, 50.0, 60.0


def say(*args, **kwargs):
    if not JSON:
        print(*args, **kwargs)


def es(t):
    return 6.112 * math.exp(17.62 * t / (243.12 + t))


def zone_rh(t_out, rh_out, share):
    e = share * rh_out / 100 * es(t_out) + (1 - share) * RH_IN / 100 * es(T_IN)
    t = share * t_out + (1 - share) * T_IN
    return t, 100 * e / es(t)


w = json.load(open(f"{DATA}/weather/harrisburg-2026-11-20.json"))["hourly"]
times = pd.to_datetime(w["time"])
shift = NOW.normalize() - times[0].normalize()
zones = pd.read_csv(f"{DATA}/basketloop/storageZones.csv")
where = pd.read_csv(f"{DATA}/basketloop/componentZones.csv").set_index("ProductId").ZoneId
inv = pd.read_csv(f"{DATA}/crunchco/productInventory.csv")
products = pd.read_csv(f"{DATA}/crunchco/products.csv").set_index("ID")
pol = pd.read_csv(f"{DATA}/crunchco/purchaseOrderLines.csv")
cost = (pol.Value / pol.Quantity).groupby(pol.ProductId).first()
inv["exp"] = pd.to_datetime(inv.ExpirationDate)
stock = inv[(inv.exp - NOW > pd.Timedelta(days=21)) & (inv.Quantity > 0)].copy()
stock = stock[stock.ProductId.map(products.Category) != "Packaging"]
stock["zone"] = stock.ProductId.map(where)
stock["value"] = stock.Quantity * stock.ProductId.map(cost)

say(f"replay shift {shift}; window {NOW} -> {NOW + pd.Timedelta(hours=72)}")
for _, z in zones.iterrows():
    rows = []
    for t, T, RH in zip(times + shift, w["temperature_2m"], w["relative_humidity_2m"]):
        tz, rz = zone_rh(T, RH, z.OutdoorAirShare)
        rows.append((t, round(T, 1), RH, round(tz, 1), round(rz, 1)))
    s = pd.DataFrame(rows, columns=["time", "tOut", "rhOut", "tZone", "rhZone"])
    nxt = s[(s.time > NOW) & (s.time <= NOW + pd.Timedelta(hours=72))]
    warn, watch = nxt[nxt.rhZone > WARN], nxt[nxt.rhZone > WATCH]
    held = stock[stock.zone == z.ZoneId]
    say(f"\n{z.ZoneId} ({z.Name}, outdoor air {z.OutdoorAirShare:.0%}): next 72 h max {nxt.rhZone.max()}%, "
          f"{len(watch)} h above 50%, {len(warn)} h above 60%")
    if len(warn):
        f = warn.iloc[0]
        say(f"  first hour above 60%: {f.time} zone {f.rhZone}% at {f.tZone} C (outdoor {f.tOut} C, {f.rhOut}%)")
        say("  hours above 60%:", ", ".join(f"{r.time:%d/%m %H:%M} {r.rhZone}" for _, r in warn.iterrows()))
    say(f"  sensitive shippable stock: {len(held)} lots, {held.Quantity.sum():.0f} units, ${held.value.sum():,.2f}",
          {p: int(q) for p, q in held.groupby("ProductId").Quantity.sum().items()})
    summary[z.ZoneId] = {"hours": len(nxt), "max": float(nxt.rhZone.max()),
                         "maxAt": str(nxt.loc[nxt.rhZone.idxmax()].time), "warnHours": len(warn),
                         "firstWarn": str(warn.iloc[0].time) if len(warn) else "", "sensitiveUnits": int(held.Quantity.sum())}
if JSON:
    print(json.dumps(summary))
