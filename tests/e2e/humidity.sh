#!/usr/bin/env bash
# End-to-end check of task 3 on a fresh container of the built image (docker compose up --force-recreate): the weather
# service brings the recorded week in through the Production (replay mode), the racks by the loading doors go above
# 60% RH tomorrow at 08:00 with 2,480 units of candy there, SCO opens an issue, Sam moves the stock to the driest zone.
# Run from the repository root after "docker compose build". Expected numbers: scripts/reference_humidity.py.
set -u
P=${BL_WEB_PORT:-$(grep -s '^BL_WEB_PORT=' .env | cut -d= -f2 | tr -d '\r')}; P=${P:-52773}; B="http://localhost:$P/api/SC"; FAIL=0
ok() { if [ "$2" = "$3" ]; then echo "PASS $1 ($2)"; else echo "FAIL $1: got '$2', expected '$3'"; FAIL=1; fi; }
sql() { MSYS_NO_PATHCONV=1 docker exec -i basketloop iris session IRIS -U SC <<EOS 2>/dev/null | grep "^=" | cut -c2-
set rs = ##class(%SQL.Statement).%ExecDirect(, "$1")
while rs.%Next() { write "=", rs.%GetData(1), ! }
halt
EOS
}
docker compose up -d --force-recreate > /dev/null 2>&1
for i in $(seq 1 60); do
  st=$(sql "SELECT status FROM SC_Data.Issue WHERE triggerObjectId = 'HumidityRiskNext72h'")
  [ "$st" = workflow ] && break; sleep 3
done
ok "humidity issue waiting for Sam" "$st" workflow
ok "weather through the Production (request and answer)" "$(sql "SELECT COUNT(*) FROM Ens.MessageHeader WHERE MessageBodyClassName %STARTSWITH 'BasketLoop.Msg.Weather'")" 2
ok "readings (168 hours, outdoor + 3 zones)" "$(sql "SELECT COUNT(*) FROM SC_Data.HumidityReading WHERE uid %STARTSWITH 'WX-'")" 672
UID_=$(sql "SELECT uid FROM SC_Data.Issue WHERE triggerObjectId = 'HumidityRiskNext72h'")
RCA=$(curl -s -u SuperUser:SYS "$B/scdata/v1/issues/$UID_" | python -P -c "import sys, json; print(json.load(sys.stdin)['latestAnalysis']['rootCauseAnalysis'])")
echo "  RCA: $RCA"
ok "first humid hour in the root cause" "$(echo "$RCA" | grep -o "62.4% RH at 08:00:00 on 2026-12-15")" "62.4% RH at 08:00:00 on 2026-12-15"
curl -s -o /dev/null -u SuperUser:SYS -H Content-Type:application/json -X POST -d '{"comment":"e2e","selectedOption":"1"}' "$B/scbi/v1/completeissueworkflow/$UID_"
sleep 20
ok "issue" "$(sql "SELECT status||' '||resolutionType FROM SC_Data.Issue WHERE uid = '$UID_'")" "closed bpl"
ok "candy moved to the chocolate room" "$(sql "SELECT SUM(quantity) FROM SC_Data.ProductInventory WHERE locationNumber = 'ZONE-CHOC' AND productId IN ('PART001','PART002')")" 2480
ok "humidity risk" "$(sql "SELECT status FROM SC_Data.RiskItem WHERE uid = 'HUMIDITY-ZONE-DOORS'")" Resolved
ok "no new humidity issue" "$(sql "SELECT COUNT(*) FROM SC_Data.Issue WHERE triggerObjectId = 'HumidityRiskNext72h'")" 1
[ $FAIL = 0 ] && echo "HUMIDITY E2E PASSED" || { echo "HUMIDITY E2E FAILED"; exit 1; }
