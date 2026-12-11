#!/usr/bin/env bash
# Times of BasketLoop on this machine, for the README section "Measured". Run from the repository root after
# "docker compose build" (with --build it times the build from scratch first). It recreates the containers of the app,
# so the data go back to Monday 14 Dec 07:30, as after the install.
#   start:   old containers removed, then docker compose up -> Brief API answers -> the 4 issues of Monday wait for Sam
#            (each poll every second);
#   reset:   POST /reset (Reset demo in the Brief) -> answer -> the 4 issues wait for Sam again;
#   memory:  of the two containers of the app once the 4 issues wait (docker stats);
#   latency: N calls in a row to three read endpoints of the Brief API, median and 95th percentile (curl time_total).
# The machine (Docker CPUs and memory) is printed first: the times depend on it.
set -u
P=${BL_WEB_PORT:-$(grep -s '^BL_WEB_PORT=' .env | cut -d= -f2 | tr -d '\r')}; P=${P:-52773}; A="http://localhost:$P/api/basketloop/v1"; N=${N:-50}
since() { python -P -c "import time; print(f'{time.time() - $1:.1f}')"; }
now() { python -P -c "import time; print(time.time())"; }
ready() { [ "$(curl -s -o /dev/null -w "%{http_code}" -u SuperUser:SYS "$A/brief")" = 200 ]; }
waiting() { curl -s -u SuperUser:SYS "$A/brief" | python -P -c "import sys, json; d = json.load(sys.stdin); print(sum(1 for c in d['decisions'] if c['status'] == 'workflow' and c.get('analysisStatus') == 'workflow'))" 2>/dev/null; }
until_four() { for i in $(seq 1 300); do [ "$(waiting)" = 4 ] && return 0; sleep 1; done; return 1; }
# When the 4 issues do not come: the state of every issue, to see which one is missing and where it stopped.
issues() { MSYS_NO_PATHCONV=1 docker exec -i basketloop iris session IRIS -U SC <<'EOS' 2>/dev/null | grep "^=" | sed 's/^=/  issue: /'
set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT status||' '||NVL(resolutionType,'')||' '||NVL(triggerObjectId,'') FROM SC_Data.Issue ORDER BY ID")
while rs.%Next() { write "=", rs.%GetData(1), ! }
halt
EOS
}

echo "machine: $(docker info --format '{{.NCPU}} {{.MemTotal}}' | python -P -c "import sys; c, m = sys.stdin.read().split(); print(f'{c} CPUs and {int(m) / 2**30:.1f} GiB of memory for Docker')")"
echo "base image: $(grep -m1 '^ARG SCO_IMAGE=' Dockerfile | cut -d= -f2)"

if [ "${1:-}" = "--build" ]; then
  t=$(now); docker compose build --no-cache > /dev/null 2>&1 || { echo "build failed"; exit 1; }
  echo "build from scratch: $(since "$t") s"
fi

# The old containers go first, outside the timing (an IRIS shutdown takes several seconds and varies).
docker compose rm -sf sco webgateway > /dev/null 2>&1
t=$(now); docker compose up -d > /dev/null 2>&1 || { echo "start: docker compose up failed"; exit 1; }
up=0; for i in $(seq 1 300); do ready && { up=1; break; }; sleep 1; done
[ "$up" = 1 ] || { echo "start: Brief API not answering after 300 s"; exit 1; }
echo "start: Brief API answers after $(since "$t") s"
until_four && echo "start: 4 issues waiting for Sam after $(since "$t") s" || { echo "start: 4 issues not there after 300 s"; issues; }
echo "memory once the issues wait: $(docker stats --no-stream --format '{{.Name}} {{.MemUsage}}' basketloop basketloop-webgateway | cut -d/ -f1 | tr -d '\r' | paste -sd ';' -)"

t=$(now); code=$(curl -s -o /dev/null -w "%{http_code}" -u SuperUser:SYS -X POST "$A/reset")
echo "reset: answer $code after $(since "$t") s"
until_four && echo "reset: 4 issues waiting for Sam after $(since "$t") s" || { echo "reset: 4 issues not there after 300 s"; issues; }

for path in "/brief" "/lots/next?item=PART004" "/picklist"; do
  curl -s -o /dev/null -u SuperUser:SYS "$A$path"
  for i in $(seq 1 "$N"); do curl -s -o /dev/null -w "%{time_total}\n" -u SuperUser:SYS "$A$path"; done | tr -d '\r' |
    python -P -c "import sys, math, statistics as s; t = sorted(float(x) * 1000 for x in sys.stdin if x.strip()); print(f'latency GET $path: median {s.median(t):.0f} ms, p95 {t[math.ceil(0.95 * len(t)) - 1]:.0f} ms ({len(t)} calls)')"
done
