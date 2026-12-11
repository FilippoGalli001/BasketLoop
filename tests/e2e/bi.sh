#!/usr/bin/env bash
# End-to-end check of the external BI: the Power BI report "Inbound: who to call" (bi/BasketLoop-Inbound.pbix, source
# project in bi/powerbi/) on the SQL views BasketLoop_BI.*, read by the read-only user bi. With the app running:
#   0. Reset demo (the view CallFirst shows Sam's decisions of the day);
#   1. the views read as bi through the superserver, as Power BI does over ODBC (IRIS's DB-API client from the
#      container), give the numbers of scripts/reference_bi.py, also filtered on one supplier as the report's slicer
#      does; the card "% late vs promised" is recomputed as its DAX measure; bi reads nothing else;
#   2. the same numbers through the ODBC driver of the report (InterSystems IRIS ODBC35) with its connection string,
#      when the driver is installed on this machine (Windows); otherwise SKIP;
#   3. the Power BI files: every JSON of the project parses, each table of the model reads one of the three views over
#      ODBC35 with the parameters IrisHost and IrisPort (1972, the default of docker-compose.yml), the per-machine
#      files (.pbi/localSettings.json, .pbi/cache.abf) stay out of git, the report shows numbers in en-US whatever the
#      Windows region of the reader (2,448 and 40.4%, not 2.448 and 40,4%), and the report inside the .pbix is the one
#      of the project (the .pbix is saved from the project in Power BI Desktop) and holds the data: its model is
#      compressed, so only by size (8/12: 49 KB with the data, 34 KB when saved without a Refresh; threshold 40 KB).
# Run from the repository root.
set -u
P=${BL_WEB_PORT:-$(grep -s '^BL_WEB_PORT=' .env | cut -d= -f2 | tr -d '\r')}; P=${P:-52773}; A="http://localhost:$P/api/basketloop/v1"
SP=${BL_SUPERSERVER_PORT:-$(grep -s '^BL_SUPERSERVER_PORT=' .env | cut -d= -f2 | tr -d '\r')}; SP=${SP:-1972}
BIPW=bi-readonly   # demo password of the read-only user (BasketLoop.Setup.BI, PASSWORD)
COCOA="Cocoa Ridge Chocolatiers"
FAIL=0
ok() { if [ "$2" = "$3" ]; then echo "PASS $1 ($2)"; else echo "FAIL $1: got '$2', expected '$3'"; FAIL=1; fi; }
waiting() { for i in $(seq 1 60); do n=$(curl -s -u SuperUser:SYS "$A/brief" | python -P -c "import sys, json; d = json.load(sys.stdin); print(sum(1 for c in d['decisions'] if c['status'] == 'workflow' and c.get('analysisStatus') == 'workflow'))" 2>/dev/null); [ "${n:-0}" = "$1" ] && break; sleep 3; done; echo "${n:-0}"; }

# IRIS's DB-API client ships with the image as a wheel; unpacked once, run with the system python3 (irispython would
# start embedded Python instead). One output line per row, values separated by a space; "ERROR <message>" on failure.
MSYS_NO_PATHCONV=1 docker exec basketloop sh -c 'rm -rf /tmp/bl-dbapi && mkdir /tmp/bl-dbapi && cd /tmp/bl-dbapi && python3 -m zipfile -e /usr/irissys/dev/python/intersystems_irispython-*.whl .'
q() { MSYS_NO_PATHCONV=1 docker exec -i -e PYTHONPATH=/tmp/bl-dbapi basketloop python3 - "$1" "$BIPW" <<'PY'
import sys, iris
sql, password = sys.argv[1], sys.argv[2]
conn = iris.connect("localhost", 1972, "SC", "bi", password)
try:
    cur = conn.cursor()
    cur.execute(sql)
    for row in cur.fetchall():
        print(" ".join("" if v is None else str(v) for v in row))
except Exception as e:
    print("ERROR", " ".join(str(e).split()))
finally:
    conn.close()
PY
}
# The checks of part 1 and 2: name, SQL, expected answer (rows joined by "|").
CHECKS=(
  "late trucks" "SELECT COUNT(DISTINCT shipmentId) FROM BasketLoop_BI.LateInbound" "64"
  "late trucks: Both, Past ETA only, Expected late only" "SELECT COUNT(DISTINCT CASE WHEN lateness = 'Both' THEN shipmentId END), COUNT(DISTINCT CASE WHEN lateness = 'Past ETA only' THEN shipmentId END), COUNT(DISTINCT CASE WHEN lateness = 'Expected late only' THEN shipmentId END) FROM BasketLoop_BI.LateInbound" "11 37 16"
  "late truck lines" "SELECT COUNT(*) FROM BasketLoop_BI.LateInbound" "118"
  "call first: trucks carrying the short component, their units" "SELECT COUNT(*), CAST(SUM(unitsOnTruck) AS INTEGER) FROM BasketLoop_BI.CallFirst" "10 2448"
  "call first: the truck to call" "SELECT callFirst, truck, samDecision, CAST(unitsShortToday AS INTEGER) FROM BasketLoop_BI.CallFirst WHERE callFirst = 'Yes'" "Yes d9882c88 Waiting for Sam 63"
  "supplier record (% late vs promised / vs requested, by supplier name)" "SELECT pctLateVsPromised, pctLateVsRequested FROM BasketLoop_BI.SupplierScorecard ORDER BY supplier" "33.0 10.5|43.5 36.3|38.2 7.3|44.4 5.6|42.7 40.4|39.8 2.6"
  "card % late vs promised (DAX measure: delivered-weighted) and delivered" "SELECT ROUND(SUM(delivered * pctLateVsPromised) / SUM(delivered), 1), SUM(delivered) FROM BasketLoop_BI.SupplierScorecard" "40.4 1667"
  "slicer on $COCOA: call first rows, late trucks, lateness kinds, record rows, lines" "SELECT (SELECT COUNT(*) FROM BasketLoop_BI.CallFirst WHERE supplier = '$COCOA'), (SELECT COUNT(DISTINCT shipmentId) FROM BasketLoop_BI.LateInbound WHERE supplier = '$COCOA'), (SELECT COUNT(DISTINCT lateness) FROM BasketLoop_BI.LateInbound WHERE supplier = '$COCOA'), (SELECT COUNT(*) FROM BasketLoop_BI.SupplierScorecard WHERE supplier = '$COCOA'), (SELECT COUNT(*) FROM BasketLoop_BI.LateInbound WHERE supplier = '$COCOA')" "4 11 3 1 21"
)
rows() { tr -d '\r' | paste -sd '|' -; }

echo "== 0. Reset demo"
ok "reset" "$(curl -s -o /dev/null -w '%{http_code}' -u SuperUser:SYS -X POST "$A/reset")" 200
ok "issues waiting for Sam" "$(waiting 4)" 4

echo "== 1. the views as bi through the superserver"
for ((i = 0; i < ${#CHECKS[@]}; i += 3)); do
  ok "${CHECKS[i]}" "$(q "${CHECKS[i+1]}" | rows)" "${CHECKS[i+2]}"
done
ok "bi cannot read a base table" "$(q "SELECT COUNT(*) FROM SC_Data.Supplier" | grep -o 'SQLCODE: <-99>')" "SQLCODE: <-99>"
ok "bi sees only the three views (outside the system schemas)" "$(q "SELECT TABLE_SCHEMA||'.'||TABLE_NAME FROM INFORMATION_SCHEMA.TABLES WHERE NOT (TABLE_SCHEMA %STARTSWITH '%') AND NOT (TABLE_SCHEMA %STARTSWITH 'INFORMATION_SCHEMA') ORDER BY TABLE_NAME" | rows)" "BasketLoop_BI.CallFirst|BasketLoop_BI.LateInbound|BasketLoop_BI.SupplierScorecard"

echo "== 2. the same through ODBC (driver InterSystems IRIS ODBC35, connection string of the report)"
PS1="${TEMP:-/tmp}/bl-odbc.ps1"  # TEMP exists on Windows only
cat > "$PS1" <<'PS'
param([string]$Port, [string]$Password, [string]$Sql)
$c = New-Object System.Data.Odbc.OdbcConnection("driver={InterSystems IRIS ODBC35};server=127.0.0.1;port=$Port;database=SC;UID=bi;PWD=$Password")
try {
  $c.Open(); $k = $c.CreateCommand(); $k.CommandText = $Sql; $r = $k.ExecuteReader()
  while ($r.Read()) { (0..($r.FieldCount - 1) | ForEach-Object { [Convert]::ToString($r.GetValue($_), [Globalization.CultureInfo]::InvariantCulture) }) -join ' ' }
} catch { "ERROR " + $_.Exception.Message } finally { $c.Close() }
PS
HAVE=$(command -v powershell.exe > /dev/null && powershell.exe -NoProfile -Command "[bool](Get-OdbcDriver -Name 'InterSystems IRIS ODBC35' -Platform '64-bit' -ErrorAction SilentlyContinue)" 2>/dev/null | tr -d '\r')
if [ "$HAVE" = True ]; then
  for ((i = 0; i < ${#CHECKS[@]}; i += 3)); do
    ok "ODBC: ${CHECKS[i]}" "$(powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w "$PS1")" -Port "$SP" -Password "$BIPW" -Sql "${CHECKS[i+1]}" | rows)" "${CHECKS[i+2]}"
  done
else
  echo "SKIP ODBC: driver InterSystems IRIS ODBC35 (64-bit) not installed here"
fi
rm -f "$PS1"

echo "== 3. the Power BI files"
FILES=$(python -P - <<'PY'
import glob, json, os, re, subprocess, zipfile
R = "bi/powerbi"
out = {}
names = [f for f in glob.glob(f"{R}/**/*", recursive=True) if os.path.isfile(f) and f.endswith((".json", ".pbip", ".pbir", ".pbism", ".platform"))
         and "/.pbi/" not in f.replace(os.sep, "/")]
bad = []
for f in names:
    try:
        json.load(open(f, encoding="utf-8-sig"))
    except Exception:
        bad.append(f)
out["json"] = f"{len(names)} files, {len(bad)} broken"
tables = {}
for f in glob.glob(f"{R}/BasketLoopInbound.SemanticModel/definition/tables/*.tmdl"):
    t = open(f, encoding="utf-8-sig").read()
    m = re.search(r'Odbc\.Query\(Conn, "SELECT \* FROM (BasketLoop_BI\.\w+)"\)', t)
    if m:
        tables[os.path.basename(f)[:-5]] = (m.group(1), 'driver={InterSystems IRIS ODBC35};server=" & IrisHost & ";port=" & Text.From(IrisPort) & ";database=SC' in t)
out["tables"] = " ".join(f"{k}={v[0]}:{'odbc35' if v[1] else 'other'}" for k, v in sorted(tables.items()))
e = open(f"{R}/BasketLoopInbound.SemanticModel/definition/expressions.tmdl", encoding="utf-8-sig").read()
out["params"] = " ".join(" ".join(m) for m in re.findall(r'expression (Iris\w+) = ("?[\w.]+"?)', e))
local = [f for f in glob.glob(f"{R}/**/.pbi/*", recursive=True) if f.endswith(("localSettings.json", "cache.abf"))]
# No local file (a clean clone): nothing to check; git with no path would list the whole repository.
ignored = subprocess.run(["git", "check-ignore", "--", *local], capture_output=True, text=True).stdout.split() if local else []
tracked = subprocess.run(["git", "ls-files", "--", *local], capture_output=True, text=True).stdout.split() if local else []
out["locale"] = json.load(open(f"{R}/BasketLoopInbound.Report/definition/report.json", encoding="utf-8-sig")).get("settings", {}).get("locale", "none")
out["local"] = f"{len(local)} local files, {len(ignored)} ignored, {len(tracked)} tracked"
z = zipfile.ZipFile("bi/BasketLoop-Inbound.pbix")
out["pbix"] = "zip " + ("DataModel" if "DataModel" in z.namelist() else "no DataModel")
out["pbixdata"] = "yes" if "DataModel" in z.namelist() and z.getinfo("DataModel").file_size > 40000 else "no"  # see the header
diff = []
for n in z.namelist():
    if not n.startswith("Report/"):
        continue
    a = json.loads(z.read(n).decode("utf-8-sig"))
    p = os.path.join(R, "BasketLoopInbound.Report", n[len("Report/"):])
    b = json.load(open(p, encoding="utf-8-sig")) if os.path.exists(p) else None
    if n.endswith("definition/report.json"):  # the state of the side pane is saved only in the .pbix
        a.pop("objects", None); (b or {}).pop("objects", None)
    if a != b:
        diff.append(n[len("Report/"):])
out["pbixreport"] = "same as the project" if not diff else "differs: " + " ".join(diff)
for k, v in out.items():
    print(f"{k}\t{v}")
PY
)
get() { echo "$FILES" | tr -d '\r' | grep "^$1"$'\t' | cut -f2; }
ok "project JSON files parse" "$(get json | sed 's/^[0-9]* files, //')" "0 broken"
ok "each table reads one view over ODBC35 with IrisHost and IrisPort" "$(get tables)" "CallFirst=BasketLoop_BI.CallFirst:odbc35 LateInbound=BasketLoop_BI.LateInbound:odbc35 SupplierScorecard=BasketLoop_BI.SupplierScorecard:odbc35"
ok "parameters (default port of docker-compose.yml)" "$(get params)" 'IrisHost "127.0.0.1" IrisPort 1972'
ok "report number format en-US (Options, Current file, Regional settings)" "$(get locale)" "en-US"
ok "per-machine files out of git" "$(get local | sed 's/^[0-9]* local files, //')" "$(get local | cut -d' ' -f1) ignored, 0 tracked"
ok ".pbix is a Power BI file with its data model" "$(get pbix)" "zip DataModel"
ok ".pbix saved with the data (model over 40 KB)" "$(get pbixdata)" "yes"
ok "report inside the .pbix = report of the project" "$(get pbixreport)" "same as the project"

[ $FAIL = 0 ] && echo "BI E2E PASSED" || { echo "BI E2E FAILED"; exit 1; }
