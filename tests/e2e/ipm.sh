#!/usr/bin/env bash
# End-to-end check of the IPM install of the README (section B) on a clean SCO CE instance: the base image of the
# Dockerfile with the standard web gateway (no /brief alias of our Apache, the example's CSP.ini). Run from the repository root; needs internet
# access (IPM and the CrunchCo CSVs are downloaded). It installs the committed files (git archive HEAD), as a clone
# would have them (WORKTREE=1: the working tree instead, tracked and new files not ignored, to try changes before a
# commit). Containers sco-ipmtest and sco-ipmtest-webgateway (web port IPM_WEB_PORT, default 52793), removed at the end
# unless KEEP=1.
#   1. IPM 0.10.10 in %SYS, mapped to every namespace (ipm.script: the commands of the README);
#   2. zpm "load" of the package in SC;
#   3. the 4 issues of Monday waiting for Sam;
#   4. zpm "list" (basketloop, at the version of the installed module.xml, next to isc-supply-chain) and zpm "test"
#      (every unit test passes), then the 4 issues again (the tests run on the live data, in transactions that are
#      rolled back);
#   5. the two curl checks of the README, the Brief page at /csp/basketloop/index.html and the IRIS BI dashboard
#      through the standard web gateway. The gateway serves the page as ISO-8859-1, whatever its <meta charset>
#      says: the page must be plain ASCII, or every "·" and "→" in it shows as two or three wrong characters.
# When the 4 issues do not come it prints every issue and open risk, and keeps the containers.
set -u
export SCO_IMAGE=$(grep -m1 '^ARG SCO_IMAGE=' Dockerfile | cut -d= -f2)
export IPM_WEB_PORT=${IPM_WEB_PORT:-52793}
B="http://localhost:$IPM_WEB_PORT"; DC="docker compose -f tests/e2e/ipm/docker-compose.yml"; FAIL=0
ok() { if [ "$2" = "$3" ]; then echo "PASS $1 ($2)"; else echo "FAIL $1: got '$2', expected '$3'"; FAIL=1; fi; }
has() { if echo "$2" | grep -q -- "$3"; then echo "PASS $1"; else echo "FAIL $1: '$3' not found, last lines:"; echo "$2" | tail -15 | sed 's/^/     /'; FAIL=1; fi; }
session() { MSYS_NO_PATHCONV=1 docker exec -i sco-ipmtest iris session IRIS 2>&1 | sed 's/\x1b\[[0-9;]*m//g'; }
title() { grep -o '<title>[^<]*</title>' | head -1; }
sql() { MSYS_NO_PATHCONV=1 docker exec -i sco-ipmtest iris session IRIS -U SC <<EOS 2>/dev/null | grep "^=" | cut -c2-
set rs = ##class(%SQL.Statement).%ExecDirect(, "$1")
while rs.%Next() { write "=", rs.%GetData(1), ! }
halt
EOS
}
four() {
  t=$SECONDS
  for i in $(seq 1 60); do n=$(waiting); [ "$n" = 4 ] && break; sleep 3; done
  ok "issues waiting for Sam $1, after $((SECONDS - t)) s (lot, shortage, truck, humidity)" "${n:-0}" 4
  [ "${n:-0}" = 4 ] && return
  KEEP=1
  sql "SELECT ID||' '||status||' '||NVL(resolutionType,'')||' '||NVL(resolutionUser,'')||' '||NVL(triggerObjectId,'')||' '||NVL(impactedObjectId,'')||' '||lastUpdatedTime FROM SC_Data.Issue ORDER BY ID" | sed 's/^/     issue: /'
  sql "SELECT uid||' '||riskType||' '||status||' '||computedAt FROM SC_Data.RiskItem WHERE status <> 'Resolved' ORDER BY uid" | sed 's/^/     risk: /'
}
waiting() { curl -s -m 30 -u SuperUser:SYS "$B/api/basketloop/v1/brief" | python -P -c "import sys, json; d = json.load(sys.stdin); print(sum(1 for c in d['decisions'] if c['status'] == 'workflow' and c.get('analysisStatus') == 'workflow'))" 2>/dev/null; }

if [ "${WORKTREE:-0}" = 1 ]; then
  echo "installs: the working tree"; pack() { git ls-files -z --cached --others --exclude-standard | tar --null --ignore-failed-read -T - -cf -; }
  MODULE=$(cat module.xml)
else
  echo "installs: commit $(git log -1 --format='%h %s')"; pack() { git archive --format=tar HEAD; }
  MODULE=$(git show HEAD:module.xml)
fi
echo "base image: $SCO_IMAGE"
$DC down -v > /dev/null 2>&1
$DC up -d > /dev/null 2>&1 || { echo "FAIL docker compose up"; exit 1; }
for i in $(seq 1 60); do [ "$(docker inspect -f '{{.State.Health.Status}}' sco-ipmtest 2>/dev/null)" = healthy ] && break; sleep 3; done
pack | MSYS_NO_PATHCONV=1 docker exec -i sco-ipmtest sh -c 'mkdir -p /home/irisowner/basketloop && tar -x -C /home/irisowner/basketloop'

t=$SECONDS; out=$(session < ipm.script)
has "IPM 0.10.10 installed in %SYS and mapped ($((SECONDS - t)) s)" "$out" "IPM INSTALL OK"
t=$SECONDS; out=$(printf '%s\n' 'zn "SC"' 'zpm "load /home/irisowner/basketloop"' 'halt' | session)
has "zpm load: package activated ($((SECONDS - t)) s)" "$out" "basketloop.*Activate SUCCESS"
four "after the install"
out=$(printf '%s\n' 'zn "SC"' 'zpm "list"' 'halt' | session)
VERSION=$(echo "$MODULE" | grep -m1 -o '<Version>[^<]*</Version>' | sed 's/<[^>]*>//g')
has "zpm list: basketloop $VERSION, as in module.xml" "$out" "basketloop  *${VERSION//./\\.}\b"
has "zpm list: isc-supply-chain 1.7" "$out" "isc-supply-chain  *1\.7\."
t=$SECONDS; out=$(printf '%s\n' 'zn "SC"' 'zpm "test basketloop"' 'halt' | session)
echo "     zpm test: $(echo "$out" | grep -m1 '^Methods:'); $(echo "$out" | grep -m1 '^Assertions:') ($((SECONDS - t)) s)"
N=$(grep -h "^Method Test" tests/BasketLoop/Test/*.cls | wc -l | tr -d ' ')
has "zpm test: all $N methods passed" "$out" "^Methods: $N total, $N passed, 0 failed"
four "after zpm test"

has "README curl 1: API docs spec with DPI-I-767" "$(curl -s -m 30 "$B/api/basketloop/v1/docs/openapi.json")" '"DPI-I-767"'
ok "README curl 2: next gingerbread lot (lot, free units, pick by, lots skipped)" "$(curl -s -m 30 -u SuperUser:SYS "$B/api/basketloop/v1/lots/next?item=PART004" | python -P -c "import sys, json; d = json.load(sys.stdin); print(d['lot']['lotId'][:8], d['lot']['free'], d['lot']['pickBy'], len(d['skippedLots']))" 2>&1)" "7c6c1fec 93 2026-12-14 16:46:00 5"
page=$(curl -s -m 30 "$B/csp/basketloop/index.html")
ok "Brief page at /csp/basketloop/index.html" "$(echo "$page" | title)" "<title>BasketLoop</title>"
ok "Brief page: bytes above 127 (charset of the gateway: $(curl -s -m 30 -o /dev/null -w '%{content_type}' "$B/csp/basketloop/index.html"))" "$(printf '%s' "$page" | LC_ALL=C tr -d '\000-\177' | wc -c | tr -d ' ')" 0
ok "Brief API without a password" "$(curl -s -m 30 -o /dev/null -w '%{http_code}' "$B/api/basketloop/v1/brief")" 401
ok "IRIS BI dashboard of the page" "$(curl -s -m 30 -u SuperUser:SYS "$B/csp/basketloop/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=BasketLoop/Warehouse.dashboard" | title)" "<title>Dashboard Viewer</title>"

[ "${KEEP:-0}" = 1 ] && echo "containers kept: sco-ipmtest, sco-ipmtest-webgateway ($B)" || $DC down -v > /dev/null 2>&1
[ "$FAIL" = 0 ] && echo "IPM E2E PASSED" || echo "IPM E2E FAILED"
exit $FAIL
