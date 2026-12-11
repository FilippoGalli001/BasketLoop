#!/usr/bin/env bash
# End-to-end check of the two views of the page that the API reads for it, with the app running (docker compose up):
#   1. GET /baskets after Reset demo against scripts/reference_baskets.py (from the CSVs): totals, every basket (due
#      units and lines, status, short components, margin), every component (free, need, short, on hand, SCO thresholds
#      and band, overdue trucks, nearest truck);
#   2. GET /humidity against scripts/reference_humidity.py: 72 hourly points per zone, max and when, hours above 60%,
#      first hour above 60%, sensitive units;
#   3. Sam decides the shortage (option A, oldest orders first): the baskets it reserves leave "due" and count as
#      reserved (due + reserved = the due of step 1).
# Run from the repository root; needs python with pandas and the CSVs in data/crunchco (scripts/fetch_dataset.sh).
set -u
P=${BL_WEB_PORT:-$(grep -s '^BL_WEB_PORT=' .env | cut -d= -f2 | tr -d '\r')}; P=${P:-52773}; A="http://localhost:$P/api/basketloop/v1"; FAIL=0
T=$(mktemp -d)
ok() { if [ "$2" = "$3" ]; then echo "PASS $1 ($2)"; else echo "FAIL $1: got '$2', expected '$3'"; FAIL=1; fi; }
api() { curl -s -u SuperUser:SYS "$A$1"; }
waiting() { api /brief | python -P -c "import sys, json; d = json.load(sys.stdin); print(sum(1 for c in d['decisions'] if c['status'] == 'workflow' and c.get('analysisStatus') == 'workflow'))" 2>/dev/null; }

curl -s -o /dev/null -u SuperUser:SYS -X POST "$A/reset"
for i in $(seq 1 60); do [ "$(waiting)" = 4 ] && break; sleep 3; done
ok "issues waiting for Sam after Reset demo" "$(waiting)" 4

echo "== 1. baskets view against scripts/reference_baskets.py"
api /baskets > "$T/api.json"
python -P scripts/reference_baskets.py data/crunchco --json > "$T/ref.json"
python -P - "$T/api.json" "$T/ref.json" <<'EOF' || FAIL=1
import json, sys
api, ref = (json.load(open(f)) for f in sys.argv[1:3])
bad = 0
def check(what, got, want):
    global bad
    if got != want:
        bad += 1
        print(f"FAIL {what}: got {got!r}, expected {want!r}")
for k in ("referenceTime", "dueBy"):
    check(k, api[k], ref[k])
for k, v in ref["totals"].items():
    check(f"totals.{k}", api["totals"][k], v)
check("basket ids", [b["id"] for b in api["baskets"]], [b["id"] for b in ref["baskets"]])
for a, r in zip(api["baskets"], ref["baskets"]):
    for k in ("name", "margin", "dueUnits", "dueLines", "status", "short"):
        check(f"{r['id']}.{k}", a[k], r[k])
    check(f"{r['id']}.reservedUnits", a["reservedUnits"], 0)
check("component ids", [c["id"] for c in api["components"]], [c["id"] for c in ref["components"]])
for a, r in zip(api["components"], ref["components"]):
    for k in ("name", "free", "need", "short", "onHand", "lower", "upper", "band", "trucks", "truckUnits"):
        check(f"{r['id']}.{k}", a.get(k), r.get(k))
    for k in ("shipmentId", "supplierId", "eta", "expected", "units"):
        check(f"{r['id']}.nextTruck.{k}", (a.get("nextTruck") or {}).get(k), (r.get("nextTruck") or {}).get(k))
t = ref["totals"]
print(("PASS" if not bad else "FAIL") + f" baskets view: {len(ref['baskets'])} baskets, {len(ref['components'])} components "
      f"({t['dueUnits']} due, {t['shortUnits']} short of {', '.join(t['short'])}), {bad} differences")
sys.exit(1 if bad else 0)
EOF

echo "== 2. humidity series against scripts/reference_humidity.py"
api /humidity > "$T/hum.json"
python -P scripts/reference_humidity.py data --json > "$T/humref.json"
python -P - "$T/hum.json" "$T/humref.json" <<'EOF' || FAIL=1
import json, sys
api, ref = (json.load(open(f)) for f in sys.argv[1:3])
series = {s["zone"]: s for s in api["series"]}
bad = 0
def check(what, got, want):
    global bad
    if got != want:
        bad += 1
        print(f"FAIL {what}: got {got!r}, expected {want!r}")
check("window", (api["from"], api["to"], api["watch"], api["warn"]), ("2026-12-14 07:30:00", "2026-12-17 07:30:00", 50, 60))
check("series", list(series), ["OUTDOOR"] + list(ref))
for zone, r in ref.items():
    s = series.get(zone, {})
    check(f"{zone}.points", len(s.get("points", [])), r["hours"])
    for k in ("max", "maxAt", "warnHours", "firstWarn", "sensitiveUnits"):
        check(f"{zone}.{k}", s.get(k), r[k])
d = ref["ZONE-DOORS"]
print(("PASS" if not bad else "FAIL") + f" humidity series: {len(ref)} zones + outdoor, doors max {d['max']}% at {d['maxAt']}, "
      f"{d['sensitiveUnits']} sensitive units there, {bad} differences")
sys.exit(1 if bad else 0)
EOF

echo "== 3. Sam decides the shortage (option A)"
ISSUE=$(api /brief | python -P -c "import sys, json; print(next(c['issueId'] for c in json.load(sys.stdin)['decisions'] if c['kpi'] == 'ShortageToday'))")
ok "decision accepted by SCO" "$(curl -s -o /dev/null -w '%{http_code}' -u SuperUser:SYS -X POST -H 'Content-Type: application/json' -d '{"option": "1"}' "$A/decisions/$ISSUE")" 202
for i in $(seq 1 40); do
  st=$(api /brief | python -P -c "import sys, json; print(next(c['status'] for c in json.load(sys.stdin)['decisions'] if c['issueId'] == '$ISSUE'))")
  [ "$st" = closed ] && break; sleep 3
done
ok "shortage issue closed" "$st" closed
api /baskets > "$T/after.json"
python -P - "$T/api.json" "$T/after.json" <<'EOF' || FAIL=1
import json, sys
before, after = (json.load(open(f)) for f in sys.argv[1:3])
b, a = before["totals"], after["totals"]
ok = a["reservedUnits"] > 0 and a["dueUnits"] + a["reservedUnits"] == b["dueUnits"]
print(("PASS" if ok else "FAIL") + f" reserved baskets leave due: before {b['dueUnits']} due; after {a['dueUnits']} due + "
      f"{a['reservedUnits']} reserved on {a['reservedLines']} lines")
sys.exit(0 if ok else 1)
EOF

rm -rf "$T"
[ "$FAIL" = 0 ] && echo "E2E PASSED" || echo "E2E FAILED"
exit $FAIL
