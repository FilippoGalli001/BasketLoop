#!/usr/bin/env bash
# End-to-end check of Sam's two flows on the shortage of today, each on a fresh container of the built image
# (docker compose up --force-recreate). Run from the repository root after "docker compose build".
#   flow (b): Sam decides the candy cane shortage with option C (oldest orders first + reminder): 39 lines reserved,
#             one reminder to the mock supplier portal, the shortage issue closed by Sam's decision (bpl), the dock
#             issue closed by itself (noLongerValid) and its Workflow task closed, no new issue after a minute; on
#             Tuesday the reminder expires and the truck comes back as a new issue (a new risk record, SCO bug #9);
#   flow (a): Sam confirms the nearest truck at the dock first: 3 lots, 510 candy canes, the dock issue closed by Sam's
#             decision, the shortage issue closed by itself.
# Expected numbers: scripts/reference_dock.py. Also checks that the risk engine service stayed idle during the build.
set -u
P=${BL_WEB_PORT:-$(grep -s '^BL_WEB_PORT=' .env | cut -d= -f2 | tr -d '\r')}; P=${P:-52773}; B="http://localhost:$P/api/SC"; FAIL=0
ok() { if [ "$2" = "$3" ]; then echo "PASS $1 ($2)"; else echo "FAIL $1: got '$2', expected '$3'"; FAIL=1; fi; }
sql() { MSYS_NO_PATHCONV=1 docker exec -i basketloop iris session IRIS -U SC <<EOS 2>/dev/null | grep "^=" | cut -c2-
set rs = ##class(%SQL.Statement).%ExecDirect(, "$1")
while rs.%Next() { write "=", rs.%GetData(1), ! }
halt
EOS
}
issue() { sql "SELECT status||' '||NVL(resolutionType,'') FROM SC_Data.Issue WHERE triggerObjectId = '$1' ORDER BY ID DESC" | head -1; }
fresh() {
  docker compose up -d --force-recreate > /dev/null 2>&1
  # Up to 5 minutes: once (4/12, full run with a 1.2 GB BI container next to IRIS) the fourth issue was not there after
  # 3 minutes.
  start=$SECONDS
  for i in $(seq 1 100); do
    n=$(sql "SELECT COUNT(*) FROM SC_Data.Issue i WHERE i.status = 'workflow'")
    [ "${n:-0}" = 4 ] && break; sleep 3
  done
  echo "     (issues after $((SECONDS - start)) s)"
  [ "${n:-0}" = 4 ] || sql "SELECT status||' '||NVL(triggerObjectId,'')||' '||NVL(description,'') FROM SC_Data.Issue ORDER BY ID" | sed 's/^/     issue: /'
  ok "issues waiting for Sam (lot, shortage, truck, humidity)" "${n:-0}" 4
  ok "risk engine idle during the build" "$(sql "SELECT COUNT(*) FROM Ens_Util.Log WHERE ConfigName = 'BasketLoop Risk Engine' AND Text %STARTSWITH 'Risk engine refresh'")" 1
}
decide() {
  uid=$(sql "SELECT uid FROM SC_Data.Issue WHERE triggerObjectId = '$1' AND status = 'workflow'")
  curl -s -o /dev/null -u SuperUser:SYS -H Content-Type:application/json -X POST -d "{\"comment\":\"e2e\",\"selectedOption\":\"$2\"}" "$B/scbi/v1/completeissueworkflow/$uid"
  sleep 25
}

echo "== flow (b): option C without a confirmed truck"
fresh
decide ShortageToday 3
ok "lines reserved" "$(sql "SELECT COUNT(DISTINCT salesOrderLineId) FROM SC_Data.Reservation WHERE status = 'Reserved'")" 39
ok "candy canes reserved" "$(sql "SELECT SUM(quantityReserved) FROM SC_Data.ProductInventory WHERE productId = 'PART001'")" 70
ok "reminders to the supplier portal" "$(sql "SELECT COUNT(*) FROM Ens.MessageHeader WHERE MessageBodyClassName = 'BasketLoop.Msg.SupplierReminder'")" 1
ok "shortage issue" "$(issue ShortageToday)" "closed bpl"
ok "dock issue" "$(issue DockCheckInToday)" "closed noLongerValid"
ok "tasks in Sam's inbox (lot and humidity)" "$(sql "SELECT COUNT(*) FROM EnsLib_Workflow.Worklist")" 2
sleep 65
ok "no new issue after a minute" "$(sql "SELECT COUNT(*) FROM SC_Data.Issue")" 4
# Tuesday 07:30: the reminder has expired and the truck risk opens again. SCO never raises a second issue for a record
# whose issue is closed (sco-bug-reports #9), so the risk comes back as a new record, and SCO opens its issue.
MSYS_NO_PATHCONV=1 docker exec -i basketloop iris session IRIS -U SC > /dev/null 2>&1 <<'EOS'
do ##class(BasketLoop.Clock).Set("2026-12-15 07:30:00")
do ##class(BasketLoop.Risk.Engine).Refresh(1)
halt
EOS
for i in $(seq 1 40); do st=$(sql "SELECT status FROM SC_Data.Issue WHERE impactedObjectId = 'DOCK-PART001~2'"); [ "$st" = workflow ] && break; sleep 3; done
ok "Tuesday: the truck comes back to Sam as a new issue (SCO bug #9 worked around)" "$st" workflow

echo "== flow (a): truck confirmed before the decision"
fresh
decide DockCheckInToday 1
ok "candy canes in stock" "$(sql "SELECT SUM(quantity) FROM SC_Data.ProductInventory WHERE productId = 'PART001'")" 510
ok "lots received" "$(sql "SELECT COUNT(*) FROM SC_Data.ProductInventory WHERE lotNumber = 'd9882c88-e199-4d8b-a7c6-42243814230c'")" 3
ok "truck" "$(sql "SELECT status FROM SC_Data.SupplyShipment WHERE uid = 'd9882c88-e199-4d8b-a7c6-42243814230c'")" Delivered
ok "dock issue" "$(issue DockCheckInToday)" "closed bpl"
ok "shortage issue" "$(issue ShortageToday)" "closed noLongerValid"

[ $FAIL = 0 ] && echo "E2E PASSED" || { echo "E2E FAILED"; exit 1; }
