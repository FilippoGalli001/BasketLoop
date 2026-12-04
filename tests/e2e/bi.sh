#!/usr/bin/env bash
# End-to-end check of the external BI (compose profile "bi"): Metabase with the patched IRIS driver (bi/Dockerfile),
# the dashboard "Inbound: who to call" built by bi-setup, read through its public link as a visitor would, and the
# read-only user bi. Run from the repository root after "docker compose build". Expected numbers: scripts/reference_bi.py.
set -u
P=$(grep MB_WEB_PORT .env | cut -d= -f2)
MBP=$(grep '^MB_BI_PORT=' .env 2>/dev/null | cut -d= -f2); MBP=${MBP:-3030}; M="http://localhost:$MBP"
ADMIN=$(grep '^MB_ADMIN_EMAIL=' .env 2>/dev/null | cut -d= -f2); ADMIN=${ADMIN:-admin@mondaybrief.local}
PASS=$(grep '^MB_ADMIN_PASSWORD=' .env 2>/dev/null | cut -d= -f2); PASS=${PASS:-MondayBrief-BI-2026}
FAIL=0
ok() { if [ "$2" = "$3" ]; then echo "PASS $1 ($2)"; else echo "FAIL $1: got '$2', expected '$3'"; FAIL=1; fi; }
json() { python -P -c "import sys, json; d = json.load(sys.stdin); print($1)"; }
# Rows of a dashboard question through the public link, optionally filtered on one supplier.
pub() { python -P - "$M" "$UUID" "$1" "${2:-}" <<'PY'
import json, sys, urllib.parse, urllib.request
m, uuid, name, supplier = sys.argv[1:5]
get = lambda p: json.loads(urllib.request.urlopen(m + p, timeout=120).read())
d = get(f"/api/public/dashboard/{uuid}")
dc = next(x for x in d["dashcards"] if x.get("card_id") and x["card"]["name"].startswith(name))
q = ""
if supplier:
    p = [{"id": "supplier", "type": "string/=", "value": [supplier], "target": dc["parameter_mappings"][0]["target"]}]
    q = "?parameters=" + urllib.parse.quote(json.dumps(p))
r = get(f"/api/public/dashboard/{uuid}/dashcard/{dc['id']}/card/{dc['card_id']}{q}")
print(json.dumps({"types": {c["name"]: c["base_type"] for c in r["data"]["cols"]}, "rows": r["data"]["rows"]}))
PY
}
setup() { docker compose --profile bi up bi-setup > /dev/null 2>&1; docker inspect -f '{{.State.ExitCode}}' sco-monday-brief-bi-setup; }
link() { curl -s "http://localhost:$P/brief/bi.json" | json "d['path']"; }

# A new Metabase each time (its volume removed): the second bi-setup run below covers the existing one.
docker compose --profile bi rm -sf metabase bi-setup > /dev/null 2>&1; docker volume rm -f sco-monday-brief_metabase-data > /dev/null
docker compose --profile bi up -d --build metabase > /dev/null 2>&1
for i in $(seq 1 60); do [ "$(docker inspect -f '{{.State.Health.Status}}' sco-monday-brief-metabase 2>/dev/null)" = healthy ] && break; sleep 5; done
ok "metabase healthy" "$(docker inspect -f '{{.State.Health.Status}}' sco-monday-brief-metabase)" healthy
# Bug seen on 4/12: ADD wrote the jar with mode 600 and the metabase user could not read it ("not a valid engine").
ok "IRIS driver loaded (jar readable by the metabase user)" "$(docker logs sco-monday-brief-metabase 2>&1 | grep -q 'Registered driver :iris-jdbc' && echo yes || echo no)" yes
ok "bi-setup exit code" "$(setup)" 0
ok "link written for the Brief page" "$(link | cut -c1-18)" "/public/dashboard/"
UUID=$(link | cut -d/ -f4)

ok "public dashboard: name, filter, questions" "$(curl -s "$M/api/public/dashboard/$UUID" | json "d['name'], [p['slug'] for p in d['parameters']], sum(1 for x in d['dashcards'] if x.get('card_id'))")" "Inbound: who to call ['supplier'] 4"
ok "late trucks: total, Both, Past ETA only, Expected late only" "$(pub "Late trucks by supplier" | json "sum(r[2] for r in d['rows']), *[sum(r[2] for r in d['rows'] if r[1] == k) for k in ('Both', 'Past ETA only', 'Expected late only')]")" "64 11 37 16"
ok "call first: trucks, the one to call, Sam" "$(pub "Call first" | json "len(d['rows']), d['rows'][0][0], d['rows'][0][3], d['rows'][0][1], d['rows'][0][7]")" "10 Yes d9882c88 Waiting for Sam 63.0"
ok "supplier record (promised, requested)" "$(pub "Supplier record" | json "' '.join(f'{r[1]}/{r[2]}' for r in d['rows'])")" "33.0/10.5 43.5/36.3 38.2/7.3 44.4/5.6 42.7/40.4 39.8/2.6"
ok "late truck lines" "$(pub "Late trucks and what" | json "len(d['rows'])")" 118
# Bug seen on 4/12: the driver never set query parameters, so every filtered question failed (invalid-query).
ok "filter Cocoa Ridge: call first, late trucks, record, lines" "$(for q in "Call first" "Late trucks by supplier" "Supplier record" "Late trucks and what"; do pub "$q" "Cocoa Ridge Chocolatiers" | json "len(d['rows'])"; done | tr -d '\r' | tr '\n' ' ')" "4 3 1 21 "
ok "filter Cocoa Ridge: its late trucks" "$(pub "Late trucks by supplier" "Cocoa Ridge Chocolatiers" | json "sum(r[2] for r in d['rows'])")" 11
# Bug seen on 4/12 (screenshot, two suppliers picked): Metabase split the record on two y-axes, 7.3 drawn above 38.2.
viz() { curl -s "$M/api/public/dashboard/$UUID" | json "next(x['card']['visualization_settings'] for x in d['dashcards'] if x.get('card_id') and x['card']['name'].startswith('$1'))$2"; }
ok "supplier record: one y-axis" "$(viz "Supplier record" ".get('graph.y_axis.auto_split')")" False
ok "late trucks: worst first, darker = worse" "$(viz "Late trucks by supplier" "['graph.series_order']" | python -P -c "import sys, ast; print([(o['key'], o['color']) for o in ast.literal_eval(sys.stdin.read())])")" "[('Both', '#a33d0a'), ('Past ETA only', '#e8621c'), ('Expected late only', '#f7a072')]"
# Bug seen on 4/12: TIMESTAMP matched the driver's "time" pattern first, so dates showed as a time of day.
ok "ETA is a date and time" "$(pub "Late trucks and what" | json "d['types']['eta'], d['types']['requested']")" "type/DateTime type/DateTime"

S=$(curl -s -H Content-Type:application/json -d "{\"username\":\"$ADMIN\",\"password\":\"$PASS\"}" "$M/api/session" | json "d['id']")
DB=$(curl -s -H "X-Metabase-Session: $S" "$M/api/database" | json "next(x['id'] for x in d['data'] if x['engine'] == 'iris-jdbc')")
native() { curl -s -H "X-Metabase-Session: $S" -H Content-Type:application/json -d "{\"database\":$DB,\"type\":\"native\",\"native\":{\"query\":\"$1\"}}" "$M/api/dataset"; }
ok "user bi reads a view" "$(native "SELECT COUNT(DISTINCT shipmentId) FROM MondayBrief_BI.LateInbound" | json "d['data']['rows'][0][0]")" 64
ok "user bi cannot read a base table" "$(native "SELECT COUNT(*) FROM SC_Data.Supplier" | json "d['status'], 'Privilege violation' in (d.get('error') or '')")" "failed True"
ok "Metabase sees only the three views" "$(curl -s -H "X-Metabase-Session: $S" "$M/api/database/$DB/metadata" | json "sorted(t['name'] for t in d['tables'])")" "['CallFirst', 'LateInbound', 'SupplierScorecard']"

ok "bi-setup again: exit code" "$(setup)" 0
ok "bi-setup again: same public link" "$(link | cut -d/ -f4)" "$UUID"
C=$(curl -s -H "X-Metabase-Session: $S" "$M/api/collection" | json "next(c['id'] for c in d if c.get('name') == 'Monday Brief')")
ok "bi-setup again: no duplicates" "$(curl -s -H "X-Metabase-Session: $S" "$M/api/collection/$C/items" | json "sorted(x['model'] for x in d['data'])")" "['card', 'card', 'card', 'card', 'dashboard']"
ok "no sample content" "$(curl -s -H "X-Metabase-Session: $S" "$M/api/collection" | json "sorted(c['name'] for c in d if not c.get('personal_owner_id') and c.get('id') != 'root')")" "['Monday Brief']"

[ $FAIL = 0 ] && echo "BI E2E PASSED" || { echo "BI E2E FAILED"; exit 1; }
