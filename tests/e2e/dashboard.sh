#!/usr/bin/env bash
# End-to-end check of task 4 on a fresh container of the built image (docker compose up --force-recreate): the IRIS BI
# dashboard page opens through the BasketLoop web app, the dashboard KPIs answer on SCO's KPI API, and the decisions
# widget changes when Sam decides (the risk cube is rebuilt by the refresh after each decision).
# Run from the repository root after "docker compose build". Expected numbers: scripts/reference_dashboard.py.
set -u
P=${BL_WEB_PORT:-$(grep -s '^BL_WEB_PORT=' .env | cut -d= -f2 | tr -d '\r')}; P=${P:-52773}; B="http://localhost:$P/api/SC"; FAIL=0
ok() { if [ "$2" = "$3" ]; then echo "PASS $1 ($2)"; else echo "FAIL $1: got '$2', expected '$3'"; FAIL=1; fi; }
sql() { MSYS_NO_PATHCONV=1 docker exec -i basketloop iris session IRIS -U SC <<EOS 2>/dev/null | grep "^=" | cut -c2-
set rs = ##class(%SQL.Statement).%ExecDirect(, "$1")
while rs.%Next() { write "=", rs.%GetData(1), ! }
halt
EOS
}
# Cell of the Decisions pivot: risks of one type in one status.
decisions() { MSYS_NO_PATHCONV=1 docker exec -i basketloop iris session IRIS -U SC <<EOS 2>/dev/null | grep "^=" | cut -c2-
set rs = ##class(%DeepSee.ResultSet).%ExecuteDirect("SELECT [Measures].[%COUNT] ON 0 FROM [BLRISKCUBE] WHERE ([riskType].[H1].[riskType].&[$1],[status].[H1].[status].&[$2])")
write "=", +rs.%GetOrdinalValue(1, 1), !
halt
EOS
}
kpi() { curl -s -u SuperUser:SYS "$B/scbi/v1/kpi/values/$1" | python -P -c "import sys, json; print(json.load(sys.stdin)['values'][0]['value'])"; }

docker compose up -d --force-recreate > /dev/null 2>&1
for i in $(seq 1 60); do
  st=$(sql "SELECT status FROM SC_Data.Issue WHERE triggerObjectId = 'LotsAtRiskToday'")
  [ "$st" = workflow ] && break; sleep 3
done
PAGE=$(curl -s -u SuperUser:SYS -w "\n%{http_code}" "http://localhost:$P/csp/basketloop/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=BasketLoop/Warehouse.dashboard")
ok "dashboard page" "$(echo "$PAGE" | tail -1)" 200
ok "dashboard title" "$(echo "$PAGE" | grep -o "dashboardTitle = 'BasketLoop: the warehouse on Monday 14 Dec 2026, 07:30'" | head -1)" "dashboardTitle = 'BasketLoop: the warehouse on Monday 14 Dec 2026, 07:30'"
# The page must carry the data of the widgets (seen on 28/11: with the query only in "mdx" every widget was empty).
ok "widgets fed by a manual query" "$(echo "$PAGE" | grep -o "dataSource = 'manual'" | wc -l | tr -d ' ')" 6
ok "inventory data in the page" "$(echo "$PAGE" | grep -c "353923" | awk '{print ($1>0)?"yes":"no"}')" yes
ok "revenue data in the page" "$(echo "$PAGE" | grep -c "Winter Wonderland Grand Basket" | awk '{print ($1>0)?"yes":"no"}')" yes
ok "% expiring inventory (SCO rounds up 51.2)" "$(kpi ExpiringInventoryShare)" 52
ok "late sales orders" "$(kpi LateSalesOrders)" 134
ok "shipped revenue" "$(kpi ShippedRevenue)" 315647.55
ok "decisions widget before: lot at risk open" "$(decisions LotAtRisk Open)" 1
UID_=$(sql "SELECT uid FROM SC_Data.Issue WHERE triggerObjectId = 'LotsAtRiskToday'")
curl -s -o /dev/null -u SuperUser:SYS -H Content-Type:application/json -X POST -d '{"comment":"e2e","selectedOption":"1"}' "$B/scbi/v1/completeissueworkflow/$UID_"
# Until the BPL has reserved and the risk cube is rebuilt: about 20 s on 16 CPUs, more on the 2 vCPUs of the demo
# server (seen on 11/12: still open after 20 s there).
for i in $(seq 1 30); do [ "$(decisions LotAtRisk Resolved)" = 1 ] && break; sleep 3; done
ok "decisions widget after pick today: lot at risk resolved" "$(decisions LotAtRisk Resolved)" 1
ok "decisions widget after pick today: none open" "$(decisions LotAtRisk Open)" 0
[ $FAIL = 0 ] && echo "DASHBOARD E2E PASSED" || { echo "DASHBOARD E2E FAILED"; exit 1; }
