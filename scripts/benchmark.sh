#!/usr/bin/env bash
# Times of Monday Brief on this machine, for the README section "Measured". Run from the repository root after
# "docker compose build" (with --build it times the build from scratch first). It recreates the containers of the app,
# so the data go back to Monday 14 Dec 07:30, as after the install.
#   start:   docker compose up --force-recreate -> Brief API answers -> the 4 issues of Monday wait for Sam
#            (each poll every second);
#   reset:   POST /reset (Reset demo in the Brief) -> answer -> the 4 issues wait for Sam again;
#   latency: N calls in a row to three read endpoints of the Brief API, median and 95th percentile (curl time_total).
# The machine (Docker CPUs and memory) is printed first: the times depend on it.
set -u
P=$(grep MB_WEB_PORT .env | cut -d= -f2); A="http://localhost:$P/api/mondaybrief/v1"; N=${N:-50}
since() { python -P -c "import time; print(f'{time.time() - $1:.1f}')"; }
now() { python -P -c "import time; print(time.time())"; }
ready() { [ "$(curl -s -o /dev/null -w "%{http_code}" -u SuperUser:SYS "$A/brief")" = 200 ]; }
waiting() { curl -s -u SuperUser:SYS "$A/brief" | python -P -c "import sys, json; d = json.load(sys.stdin); print(sum(1 for c in d['decisions'] if c['status'] == 'workflow' and c.get('analysisStatus') == 'workflow'))" 2>/dev/null; }
until_four() { for i in $(seq 1 300); do [ "$(waiting)" = 4 ] && return 0; sleep 1; done; return 1; }

echo "machine: $(docker info --format '{{.NCPU}} {{.MemTotal}}' | python -P -c "import sys; c, m = sys.stdin.read().split(); print(f'{c} CPUs and {int(m) / 2**30:.1f} GiB of memory for Docker')")"
echo "base image: $(grep -m1 '^ARG SCO_IMAGE=' Dockerfile | cut -d= -f2)"

if [ "${1:-}" = "--build" ]; then
  t=$(now); docker compose build --no-cache > /dev/null 2>&1 || { echo "build failed"; exit 1; }
  echo "build from scratch: $(since "$t") s"
fi

t=$(now); docker compose up -d --force-recreate > /dev/null 2>&1
for i in $(seq 1 300); do ready && break; sleep 1; done
echo "start: Brief API answers after $(since "$t") s"
until_four && echo "start: 4 issues waiting for Sam after $(since "$t") s" || echo "start: 4 issues not there after 300 s"

t=$(now); code=$(curl -s -o /dev/null -w "%{http_code}" -u SuperUser:SYS -X POST "$A/reset")
echo "reset: answer $code after $(since "$t") s"
until_four && echo "reset: 4 issues waiting for Sam after $(since "$t") s" || echo "reset: 4 issues not there after 300 s"

for path in "/brief" "/lots/next?item=PART004" "/picklist"; do
  curl -s -o /dev/null -u SuperUser:SYS "$A$path"
  for i in $(seq 1 "$N"); do curl -s -o /dev/null -w "%{time_total}\n" -u SuperUser:SYS "$A$path"; done | tr -d '\r' |
    python -P -c "import sys, math, statistics as s; t = sorted(float(x) * 1000 for x in sys.stdin if x.strip()); print(f'latency GET $path: median {s.median(t):.0f} ms, p95 {t[math.ceil(0.95 * len(t)) - 1]:.0f} ms ({len(t)} calls)')"
done
