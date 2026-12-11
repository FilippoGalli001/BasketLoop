#!/usr/bin/env bash
# End-to-end check of the demo user "sam" of the online demo (scripts/demo_user.sh), with the app running:
#   1. sam has only the role BasketLoop_Sam: no portal, no code, no security, no Production configuration;
#      no Read on SCO's API resources; Atelier refuses him. Not probed over HTTP: SCO's API and /api/mgmnt (a 403
#      from a %REST app logs a severity 2 event, IRIS goes to "alert" and the container healthcheck fails) and
#      portal pages (each one holds a CSP session; on 7/12 they led to "License limit exceeded" and 503s);
#   2. sam resets the demo; every read of the page (brief, baskets, humidity, pick list, next lot, spec) answers
#      exactly what SuperUser gets, except the brief's "portal" flag (the page hides the Management Portal links from
#      him); he reserves a basket and releases it through the lot API; the IRIS BI dashboard opens with its data;
#   3. sam switches the weather and takes the decisions of tests/e2e/reset.sh (lot, shortage option C, humid zone):
#      the same 86 reserved lines and 4 closed issues as SuperUser. With 2 and 4, sam calls all 11 paths of the API;
#   4. sam resets again: back to the state after the install;
#   5. no "License limit exceeded" in messages.log during the run (Community Edition: 8 license units), and IRIS
#      in the same health state as before (not "alert").
# Uses the password of webgateway/brief/demo.json if there is one; otherwise creates sam with a random password and
# removes him at the end. Run from the repository root.
set -u
P=${BL_WEB_PORT:-$(grep -s '^BL_WEB_PORT=' .env | cut -d= -f2 | tr -d '\r')}; P=${P:-52773}; B="http://localhost:$P"; A="$B/api/basketloop/v1"; FAIL=0
ok() { if [ "$2" = "$3" ]; then echo "PASS $1 ($2)"; else echo "FAIL $1: got '$2', expected '$3'"; FAIL=1; fi; }
iris() { MSYS_NO_PATHCONV=1 docker exec -i basketloop iris session IRIS -U "$1" 2>/dev/null | grep -a "^=" | cut -c2-; }
sql() { printf 'set rs = ##class(%%SQL.Statement).%%ExecDirect(, "%s")\nwhile rs.%%Next() { write "=", rs.%%GetData(1), ! }\nhalt\n' "$1" | iris SC; }
limits() { MSYS_NO_PATHCONV=1 docker exec basketloop sh -c 'grep -ac "License limit exceeded" /usr/irissys/mgr/messages.log'; }

TEMPUSER=0; TEMP=${TEMP:-/tmp}  # TEMP exists on Windows only
if [ -f webgateway/brief/demo.json ]; then
  PW=$(python -P -c "import json; print(json.load(open('webgateway/brief/demo.json'))['password'])")
else
  PW=$(python -P -c "import secrets; print('e2e-' + secrets.token_urlsafe(18).replace('-', 'x').replace('_', 'y'))"); TEMPUSER=1
  ok "temporary demo user created" "$(printf 'set sc = ##class(BasketLoop.Setup.Install).DemoUser("%s") write "=", $select(sc:"OK", 1:$system.Status.GetErrorText(sc)), !\nhalt\n' "$PW" | iris SC)" OK
fi
SAM="sam:$PW"
get() { curl -s -u "$1" "$A$2"; }
# Hash of a JSON answer without the brief's "portal" flag, the one field that differs by user.
hash() { python -P -c "import sys, json, hashlib; d = json.load(sys.stdin); d.pop('portal', None) if isinstance(d, dict) else None; print(hashlib.md5(json.dumps(d, sort_keys=True).encode()).hexdigest()[:12])" 2>/dev/null; }
brief() { get "$SAM" /brief | python -P -c "import sys, json; d = json.load(sys.stdin); $1"; }
waiting() { for i in $(seq 1 60); do n=$(brief "print(sum(1 for c in d['decisions'] if c['status'] == 'workflow' and c.get('analysisStatus') == 'workflow'))" 2>/dev/null); [ "${n:-0}" = "$1" ] && break; sleep 3; done; echo "${n:-0}"; }
# A choice SCO refuses with 409 while the issue is not waiting for Sam (after a decision that changes its data, SCO
# can analyse it again for a while; seen on 11/12 on the 2 vCPUs of the demo server: refused 15 s after pick
# today), tried again every 3 s for up to 90 s. A 409 that lasts is still a failure.
retry() { for i in $(seq 1 30); do r=$(decide "$1" "$2"); case "$r" in 409*) sleep 3 ;; *) break ;; esac; done; echo "$r"; }
# Until n issues are closed (the decisions run in the background).
closed() { for i in $(seq 1 30); do [ "$(brief "print(sum(1 for c in d['decisions'] if c['status'] == 'closed'))" 2>/dev/null)" = "$1" ] && break; sleep 3; done; }
# HTTP status and whether the body is JSON (on 7/12 SCO's own messages went before the JSON for sam).
decide() {
  id=$(brief "print([c['issueId'] for c in d['decisions'] if c['kpi'] == '$1'][0])")
  code=$(curl -s -o "$TEMP/sam-decide.txt" -w "%{http_code}" -u "$SAM" -H Content-Type:application/json -X POST -d "{\"option\":\"$2\"}" "$A/decisions/$id")
  echo "$code $(python -P -c "import sys, json; json.load(open(sys.argv[1])); print('json')" "$TEMP/sam-decide.txt" 2>/dev/null || echo text)"
}
views() { sql "SELECT COUNT(*) FROM INFORMATION_SCHEMA.VIEWS WHERE TABLE_SCHEMA = 'SAM'"; }
health() { MSYS_NO_PATHCONV=1 docker exec basketloop sh -c 'iris qlist IRIS | cut -d^ -f9'; }
LIMITS0=$(limits); HEALTH0=$(health)

echo "== 1. what sam is not allowed to do"
ok "sam's roles" "$(printf 'set sc = ##class(Security.Users).Get("sam", .p) write "=", p("Roles"), !\nhalt\n' | iris %SYS)" BasketLoop_Sam
for r in %Development %Admin_Manage %Admin_Operate %Admin_Secure %Ens_Portal %Ens_ProductionConfig %Ens_MessageContent %DB_IRISSYS; do
  ok "sam has no $r" "$(printf 'write "=", $system.Security.CheckUserPermission("sam", "%s", "U"), !\nhalt\n' "$r" | iris %SYS)" 0
done
# SCO's REST methods require Read on these resources (their public permission is only Use). Checked here rather than
# with a call: on 7/12 the 403 of /api/SC/scbi/v1/kpi/values/LateSalesOrders for sam logged a severity 2 event.
for r in SC_BI_API SC_Data_API SC_Data_Model_API SC_SAM_Execution_API SC_SAM_Template_API; do
  ok "sam cannot read $r (SCO API)" "$(printf 'write "=", $system.Security.CheckUserPermission("sam", "%s", "R"), !\nhalt\n' "$r" | iris %SYS)" 0
done
ok "Atelier refuses sam" "$(curl -s -o /dev/null -w '%{http_code}' -u "$SAM" "$B/api/atelier/")" 401
ok "wrong password refused" "$(curl -s -o /dev/null -w '%{http_code}' -u "sam:x$PW" "$A/brief")" 401

echo "== 2. sam resets, then reads what SuperUser reads"
ok "reset as sam" "$(curl -s -o /dev/null -w '%{http_code}' -u "$SAM" -X POST "$A/reset")" 200
ok "issues waiting for Sam" "$(waiting 4)" 4
for path in /brief /baskets /humidity /picklist "/lots/next?item=PART004" /_spec; do
  a=$(get "$SAM" "$path" | hash); b=$(get SuperUser:SYS "$path" | hash)
  ok "GET $path: sam reads what SuperUser reads" "$a" "$b"
done
ok "next lot as sam" "$(get "$SAM" "/lots/next?item=PART004" | python -P -c "import sys, json; d = json.load(sys.stdin); print(d['lot']['lotId'][:8], d['lot']['free'])")" "7c6c1fec 93"
ok "brief as sam: no Management Portal links" "$(brief "print(d['portal'])")" False
ok "brief as SuperUser: Management Portal links" "$(get SuperUser:SYS /brief | python -P -c "import sys, json; print(json.load(sys.stdin)['portal'])")" True
# The two writes of the lot API that the page does not call (a judge can try them from /docs/): reserve a PROD001 line
# due by today whole, then release it, as api.sh does as SuperUser.
LINE=$(sql "SELECT TOP 1 l.uid FROM SC_Data.SalesOrderLine l JOIN SC_Data.SalesOrder o ON o.uid = l.salesOrderId WHERE o.orderStatus = 'Open' AND l.productId = 'PROD001' AND l.status <> 'Reserved' AND o.requestedShipDate <= '2026-12-14 23:59:59' ORDER BY o.requestedShipDate")
ok "reserve a basket as sam" "$(curl -s -o /dev/null -w '%{http_code}' -u "$SAM" -H Content-Type:application/json -X POST -d "{\"salesOrderLineId\":\"$LINE\"}" "$A/reservations")" 201
ok "the line is reserved" "$(sql "SELECT COUNT(DISTINCT salesOrderLineId) FROM SC_Data.Reservation WHERE status = 'Reserved'")" 1
ok "release it as sam" "$(curl -s -o /dev/null -w '%{http_code}' -u "$SAM" -X DELETE "$A/reservations/$LINE")" 200
ok "nothing reserved again" "$(sql "SELECT COUNT(*) FROM SC_Data.Reservation WHERE status = 'Reserved'")" 0
ok "pick list empty again" "$(get "$SAM" /picklist | python -P -c "import sys, json; print(json.load(sys.stdin)['count'])")" 0
D="$B/csp/basketloop/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=BasketLoop/Warehouse.dashboard"
curl -s -u "$SAM" "$D" > "$TEMP/sam-dash.html"
ok "IRIS BI dashboard as sam: no error" "$(grep -c 'ERROR #' "$TEMP/sam-dash.html")" 0
# $353,923.00 of expiring inventory (KPI card and inventory widget, after the reset): the widgets have their data.
# The page of a read-only user differs from SuperUser's (no Save, no close buttons), so the HTML is not compared;
# on 7/12 the two pages were also compared as screenshots: the same six widgets with the same data.
ok "IRIS BI dashboard as sam: expiring inventory value there" "$([ "$(grep -o 353923 "$TEMP/sam-dash.html" | wc -l)" -gt 0 ] && echo yes)" yes
rm -f "$TEMP/sam-dash.html"

echo "== 3. sam switches the weather and decides"
ok "weather historical as sam" "$(curl -s -o /dev/null -w '%{http_code}' -u "$SAM" -H Content-Type:application/json -X POST -d '{"mode":"historical"}' "$A/weather")" 200
sleep 8
ok "weather replay as sam" "$(curl -s -o /dev/null -w '%{http_code}' -u "$SAM" -H Content-Type:application/json -X POST -d '{"mode":"replay"}' "$A/weather")" 200
sleep 8
ok "replay in use" "$(brief "print(d['weatherMode'], d['weather']['used'])")" "replay replay"
V0=$(views)
ok "decide the lot (pick today)" "$(decide LotsAtRiskToday 1)" "202 json"
ok "decide the shortage (option C)" "$(retry ShortageToday 3)" "202 json"
ok "decide the humid zone (move)" "$(retry HumidityRiskNext72h 1)" "202 json"
closed 4
echo "INFO views in schema SAM (SCO's scenario views) before the decisions $V0, after $(views)"
ok "lines reserved (as with SuperUser in reset.sh)" "$(sql "SELECT COUNT(DISTINCT salesOrderLineId) FROM SC_Data.Reservation WHERE status = 'Reserved'")" 86
ok "issues closed" "$(brief "print(sum(1 for c in d['decisions'] if c['status'] == 'closed'))")" 4
ok "pick list as sam" "$(get "$SAM" /picklist | hash)" "$(get SuperUser:SYS /picklist | hash)"

echo "== 4. sam resets again"
ok "reset as sam" "$(curl -s -o /dev/null -w '%{http_code}' -u "$SAM" -X POST "$A/reset")" 200
ok "issues waiting for Sam" "$(waiting 4)" 4
ok "reservations" "$(sql "SELECT COUNT(*) FROM SC_Data.Reservation")" 0
ok "KPIs" "$(brief "print(' '.join(str(k['value']) for k in d['kpis']))")" "51.2 134 40.4 62.4"

echo "== 5. license"
ok "no License limit exceeded during the run" "$(limits)" "$LIMITS0"
ok "IRIS health state as before the run (alert makes the container unhealthy)" "$(health)" "$HEALTH0"

if [ "$TEMPUSER" = 1 ]; then
  ok "temporary demo user removed" "$(printf 'set sc = ##class(BasketLoop.Setup.Install).RemoveDemoUser() write "=", $select(sc:"OK", 1:$system.Status.GetErrorText(sc)), !\nhalt\n' | iris SC)" OK
fi
[ "$FAIL" = 0 ] && echo "SAM E2E PASSED" || echo "SAM E2E FAILED"
exit $FAIL
