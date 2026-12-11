#!/usr/bin/env bash
# End-to-end check of the Brief API and the Reset demo on a fresh container of the built image
# (docker compose up --force-recreate). Sam takes every decision through POST /decisions (the lot, the candy cane
# shortage with option C, the humid zone), then POST /reset must bring back the state right after the install, and a
# new decision must work again. Run from the repository root after "docker compose build".
set -u
P=${BL_WEB_PORT:-$(grep -s '^BL_WEB_PORT=' .env | cut -d= -f2 | tr -d '\r')}; P=${P:-52773}; A="http://localhost:$P/api/basketloop/v1"; FAIL=0
ok() { if [ "$2" = "$3" ]; then echo "PASS $1 ($2)"; else echo "FAIL $1: got '$2', expected '$3'"; FAIL=1; fi; }
sql() { MSYS_NO_PATHCONV=1 docker exec -i basketloop iris session IRIS -U SC <<EOS 2>/dev/null | grep "^=" | cut -c2-
set rs = ##class(%SQL.Statement).%ExecDirect(, "$1")
while rs.%Next() { write "=", rs.%GetData(1), ! }
halt
EOS
}
brief() { curl -s -u SuperUser:SYS "$A/brief" | python -P -c "import sys, json; d = json.load(sys.stdin); $1"; }
waiting() { for i in $(seq 1 60); do n=$(brief "print(sum(1 for c in d['decisions'] if c['status'] == 'workflow' and c.get('analysisStatus') == 'workflow'))" 2>/dev/null); [ "${n:-0}" = "$1" ] && break; sleep 3; done; echo "${n:-0}"; }
# A choice SCO refuses with 409 while the issue is not waiting for Sam (after a decision that changes its data, SCO
# can analyse it again for a while; seen on 11/12 on the 2 vCPUs of the demo server: refused 15 s after pick
# today), tried again every 3 s for up to 90 s. A 409 that lasts is still a failure.
retry() { for i in $(seq 1 30); do r=$(decide "$1" "$2"); case "$r" in 409*) sleep 3 ;; *) break ;; esac; done; echo "$r"; }
# Until n issues are closed (the decisions run in the background).
closed() { for i in $(seq 1 30); do [ "$(brief "print(sum(1 for c in d['decisions'] if c['status'] == 'closed'))" 2>/dev/null)" = "$1" ] && break; sleep 3; done; }
decide() {
  id=$(brief "print([c['issueId'] for c in d['decisions'] if c['kpi'] == '$1'][0])")
  curl -s -o /dev/null -w "%{http_code}" -u SuperUser:SYS -H Content-Type:application/json -X POST -d "{\"option\":\"$2\"}" "$A/decisions/$id"
}
state() {
  ok "$1: issues waiting for Sam" "$(waiting 4)" 4
  ok "$1: reservations" "$(sql "SELECT COUNT(*) FROM SC_Data.Reservation")" 0
  ok "$1: received lots" "$(sql "SELECT COUNT(*) FROM SC_Data.ProductInventory WHERE uid %STARTSWITH 'IN-'")" 0
  ok "$1: truck d9882c88" "$(sql "SELECT status FROM SC_Data.SupplyShipment WHERE uid = 'd9882c88-e199-4d8b-a7c6-42243814230c'")" Shipped
  # Every candy cane and peppermint bark lot by the doors: 7,929 units (2,480 of them shippable, the humidity risk).
  ok "$1: candy by the doors" "$(sql "SELECT SUM(quantity) FROM SC_Data.ProductInventory WHERE locationNumber = 'ZONE-DOORS' AND productId IN ('PART001','PART002')")" 7929
  ok "$1: humidity risk units" "$(sql "SELECT quantity FROM SC_Data.RiskItem WHERE uid = 'HUMIDITY-ZONE-DOORS'")" 2480
  ok "$1: tasks in Sam's inbox (lot, truck, humidity)" "$(sql "SELECT COUNT(*) FROM EnsLib_Workflow.Worklist")" 3
  ok "$1: business clock" "$(brief "print(d['clock'])")" "2026-12-14 07:30:00"
  ok "$1: weather mode" "$(brief "print(d['weatherMode'], d['weather']['used'])")" "replay replay"
  ok "$1: KPIs" "$(brief "print(' '.join(str(k['value']) for k in d['kpis']))")" "51.2 134 40.4 62.4"
}

docker compose up -d --force-recreate > /dev/null 2>&1
state "fresh"
ok "page served by the gateway" "$(curl -s -o /dev/null -w "%{http_code}" "http://localhost:$P/brief/index.html")" 200
ok "truck card names the supplier and the short truck id" "$(brief "c = [c for c in d['decisions'] if c['kpi'] == 'DockCheckInToday'][0]; print('truck d9882c88 from Cocoa Ridge Chocolatiers (SUP-0003)' in c['rootCause'])")" True
ok "option B described for people" "$(brief "c = [c for c in d['decisions'] if c['kpi'] == 'ShortageToday'][0]; print(c['scenario']['options'][1]['description'])")" "Most baskets today, then most margin"
# Historical weather: Open-Meteo serves the business days only from about 16 days before them, so the answer depends on
# the real date of the run. Either historical is used, or the service falls back to replay and says why. Then back to
# replay, so the decisions below run on the same weather every time.
curl -s -o /dev/null -u SuperUser:SYS -H Content-Type:application/json -X POST -d '{"mode":"historical"}' "$A/weather"
sleep 8
ok "historical asked: used, or replay with the reason" "$(brief "w = d['weather']; print(d['weatherMode'], (w['used'] == 'historical' and not w['why']) or (w['used'] == 'replay' and bool(w['why'])))")" "historical True"
curl -s -o /dev/null -u SuperUser:SYS -H Content-Type:application/json -X POST -d '{"mode":"replay"}' "$A/weather"
sleep 8
ok "replay again" "$(brief "print(d['weatherMode'], d['weather']['used'])")" "replay replay"
ok "decide the lot (pick today)" "$(decide LotsAtRiskToday 1)" 202
ok "decide the shortage (option C)" "$(retry ShortageToday 3)" 202
ok "decide the humid zone (move)" "$(retry HumidityRiskNext72h 1)" 202
closed 4
ok "after the decisions: lines reserved" "$(sql "SELECT COUNT(DISTINCT salesOrderLineId) FROM SC_Data.Reservation WHERE status = 'Reserved'")" 86
ok "after the decisions: issues closed" "$(brief "print(sum(1 for c in d['decisions'] if c['status'] == 'closed'))")" 4
ok "a closed issue cannot be decided again" "$(decide LotsAtRiskToday 1)" 409
ok "reset" "$(curl -s -o /dev/null -w "%{http_code}" -u SuperUser:SYS -X POST "$A/reset")" 200
# While SCO analyses the issues again the page reads /brief every 3 s: every answer must be 200 (on 8/12 it was 500 for
# about 6 s, <INVALID OREF> in Brief.Scenario while the Scenario Analysis had no report yet).
codes=$(for i in $(seq 1 40); do curl -s -o /dev/null -w "%{http_code}
" -u SuperUser:SYS "$A/brief"; sleep 1; done | sort -u | paste -sd ' ' -)
ok "after reset: GET /brief while SCO analyses (HTTP codes in 40 s)" "$codes" 200
state "after reset"
ok "after reset: decide the shortage (option B)" "$(decide ShortageToday 2)" 202
for i in $(seq 1 30); do [ "$(sql "SELECT COUNT(DISTINCT salesOrderLineId) FROM SC_Data.Reservation WHERE status = 'Reserved'")" = 43 ] && break; sleep 3; done
ok "after reset: option B reserves 43 lines" "$(sql "SELECT COUNT(DISTINCT salesOrderLineId) FROM SC_Data.Reservation WHERE status = 'Reserved'")" 43
[ $FAIL = 0 ] && echo "RESET E2E PASSED" || { echo "RESET E2E FAILED"; exit 1; }
