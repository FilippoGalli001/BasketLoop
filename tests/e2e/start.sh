#!/usr/bin/env bash
# End-to-end check of the start of a fresh container, repeated (default 5 times, START_RUNS=n to change). Run from the
# repository root after "docker compose build". Each run recreates the containers of the app and needs, within 5
# minutes, the 4 issues of Monday waiting for Sam (lot, shortage, truck, humidity) and no open risk whose issue is
# closed as noLongerValid. Seen on 5/12 before the fix: in 2 starts out of 5 the shortage issue was born closed
# (noLongerValid) while its risk stayed open, so the Brief showed 3 cards until Reset demo (DEVLOG, 5/12).
# It also prints, per run, the issues closed as noLongerValid at start and how often the risk service repaired one
# (a new episode of the risk).
set -u
RUNS=${START_RUNS:-5}; FAIL=0
ok() { if [ "$2" = "$3" ]; then echo "PASS $1 ($2)"; else echo "FAIL $1: got '$2', expected '$3'"; FAIL=1; fi; }
sql() { MSYS_NO_PATHCONV=1 docker exec -i sco-monday-brief iris session IRIS -U SC <<EOS 2>/dev/null | grep "^=" | cut -c2-
set rs = ##class(%SQL.Statement).%ExecDirect(, "$1")
while rs.%Next() { write "=", rs.%GetData(1), ! }
halt
EOS
}
wrong="SC_Data.RiskItem r WHERE r.status = 'Open' AND EXISTS (SELECT 1 FROM SC_Data.Issue i WHERE i.impactedObjectId = r.uid AND i.status = 'closed' AND i.resolutionType = 'noLongerValid')"

for run in $(seq 1 "$RUNS"); do
  echo "== start $run of $RUNS"
  docker compose up -d --force-recreate sco webgateway > /dev/null 2>&1
  start=$SECONDS
  for i in $(seq 1 100); do
    n=$(sql "SELECT COUNT(*) FROM SC_Data.Issue i WHERE i.status = 'workflow'")
    [ "${n:-0}" = 4 ] && break; sleep 3
  done
  echo "     (issues after $((SECONDS - start)) s)"
  [ "${n:-0}" = 4 ] || sql "SELECT status||' '||NVL(resolutionType,'')||' '||NVL(triggerObjectId,'')||' '||NVL(impactedObjectId,'') FROM SC_Data.Issue ORDER BY ID" | sed 's/^/     issue: /'
  ok "issues waiting for Sam" "${n:-0}" 4
  ok "open risks with their issue closed as noLongerValid" "$(sql "SELECT COUNT(*) FROM $wrong")" 0
  echo "     issues closed as noLongerValid: $(sql "SELECT COUNT(*) FROM SC_Data.Issue WHERE resolutionType = 'noLongerValid'"), repairs: $(sql "SELECT COUNT(*) FROM Ens_Util.Log WHERE ConfigName = 'MondayBrief Risk Engine' AND Text %STARTSWITH 'Open risks with their issue closed'")"
done
[ "$FAIL" = 0 ] && echo "ALL PASSED ($RUNS starts)" || echo "SOME FAILED"
exit $FAIL
