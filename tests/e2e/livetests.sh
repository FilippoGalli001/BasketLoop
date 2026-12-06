#!/usr/bin/env bash
# End-to-end check that the unit tests can run on the live app without touching Sam's issues. Run from the repository
# root with the app running (docker compose up). The tests work on the live data in transactions that are rolled back,
# and SQL reads of other processes see uncommitted rows. Seen on 6/12: the risk service refreshed during a test and
# turned the test's closed issue into a real new episode, so SCO closed the real shortage issue (DEVLOG, 6/12).
#   1. what Dock.TestNewEpisodeAfterWrongClose does, held for 12 s (two runs of the risk service): inside a transaction,
#      a closed noLongerValid issue on the open shortage risk, with the lock the test classes hold
#      (^MondayBrief.Testing, MondayBrief.Test.Case); then rollback;
#   2. the whole unit suite (tests/run.script, as in the README).
# After each: the same 4 issues waiting for Sam (same ids), no repair logged by the risk service.
set -u
P=$(grep MB_WEB_PORT .env | cut -d= -f2); A="http://localhost:$P/api/mondaybrief/v1"; FAIL=0
ok() { if [ "$2" = "$3" ]; then echo "PASS $1 ($2)"; else echo "FAIL $1: got '$2', expected '$3'"; FAIL=1; fi; }
session() { MSYS_NO_PATHCONV=1 docker exec -i sco-monday-brief iris session IRIS -U SC 2>/dev/null; }
sql() { session <<EOS | grep "^=" | cut -c2-
set rs = ##class(%SQL.Statement).%ExecDirect(, "$1")
while rs.%Next() { write "=", rs.%GetData(1), ! }
halt
EOS
}
waiting() { sql "SELECT ID||' '||impactedObjectId FROM SC_Data.Issue WHERE status = 'workflow' ORDER BY ID" | tr '\n' ' '; }
repairs() { sql "SELECT COUNT(*) FROM Ens_Util.Log WHERE ConfigName = 'MondayBrief Risk Engine' AND Text %STARTSWITH 'Open risks with their issue closed'"; }

curl -s -o /dev/null -u SuperUser:SYS -X POST "$A/reset"
for i in $(seq 1 60); do [ "$(sql "SELECT COUNT(*) FROM SC_Data.Issue WHERE status = 'workflow'")" = 4 ] && break; sleep 2; done
before=$(waiting); r0=$(repairs)
echo "issues waiting for Sam after Reset demo: $before"

echo "== 1. a test's closed issue held for 12 s"
session <<'EOS' > /dev/null
lock +^MondayBrief.Testing#"S"
tstart
set risk = ##class(MondayBrief.Risk.Engine).Current("SHORTAGE-PART001")
set issue = ##class(SC.Data.Issue).%New(), issue.uid = "E2E-LIVETESTS", issue.description = "e2e", issue.triggerType = "KPI", issue.triggerObjectId = "ShortageToday"
set issue.impactedObjectType = "RiskItem", issue.impactedObjectId = risk.uid, issue.status = "closed", issue.severity = 1, issue.resolutionType = "noLongerValid"
do issue.%Save()
hang 12
trollback
lock -^MondayBrief.Testing#"S"
halt
EOS
sleep 10
ok "same issues waiting for Sam" "$(waiting)" "$before"
ok "no repair by the risk service" "$(repairs)" "$r0"

echo "== 2. the whole unit suite"
MSYS_NO_PATHCONV=1 docker exec -u root sco-monday-brief sh -c 'rm -rf /tmp/tests && mkdir -p /tmp/tests && chmod 777 /tmp/tests'
docker cp tests/MondayBrief sco-monday-brief:/tmp/tests/ > /dev/null && docker cp tests/run.script sco-monday-brief:/tmp/run.script > /dev/null
result=$(MSYS_NO_PATHCONV=1 docker exec -i sco-monday-brief sh -c 'iris session IRIS < /tmp/run.script' 2>&1 | grep -m1 "TESTS passed")
echo "     $result"
ok "no failed test" "${result##* }" "failed=0"
sleep 10
ok "same issues waiting for Sam" "$(waiting)" "$before"
ok "no repair by the risk service" "$(repairs)" "$r0"
[ "$FAIL" = 0 ] && echo "E2E PASSED" || echo "E2E FAILED"
exit $FAIL
