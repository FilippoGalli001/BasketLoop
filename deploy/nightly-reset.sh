#!/usr/bin/env bash
# Online demo: a new sco container from the image (the app as installed: Monday 07:30, the four issues waiting for
# Sam), the demo's accounts, then the proxy. Run it for the first start and every night from cron, for example:
#   30 3 * * * cd /opt/basketloop && bash deploy/nightly-reset.sh >> /var/log/basketloop-nightly.log 2>&1
# The proxy stays stopped until the admin accounts have their new password: a new container has the image's (SYS).
# .env: BL_ADMIN_PASSWORD (letters, digits, - and _, 16 or more), BL_DEMO_PASSWORD (see scripts/demo_user.sh),
# BL_DEMO_SITE (see deploy/docker-compose.demo.yml).
set -eu
cd "$(dirname "$0")/.."
DC="docker compose -f docker-compose.yml -f deploy/docker-compose.demo.yml"
C=${BL_CONTAINER:-basketloop}
PW=$(grep '^BL_ADMIN_PASSWORD=' .env 2>/dev/null | cut -d= -f2- || true)
if ! printf '%s' "$PW" | grep -Eq '^[A-Za-z0-9_-]{16,}$'; then
  echo "Set BL_ADMIN_PASSWORD in .env: letters, digits, - and _, 16 or more"; exit 1
fi
health() { docker inspect -f '{{.State.Health.Status}}' "$C" 2>/dev/null; }

echo "$(date -u +%FT%TZ) proxy stopped, new sco container"
$DC stop caddy >/dev/null 2>&1 || true
$DC up -d --force-recreate sco
for i in $(seq 1 120); do [ "$(health)" = healthy ] && break; sleep 5; done
[ "$(health)" = healthy ] || { echo "sco is not healthy"; exit 1; }

r=$(printf 'set sc = ##class(BasketLoop.Setup.Install).DemoAdminPassword("%s") write "=", $select(sc:"OK", 1:$system.Status.GetErrorText(sc)), !\nhalt\n' "$PW" \
  | MSYS_NO_PATHCONV=1 docker exec -i "$C" iris session IRIS -U SC | grep -a "^=" | cut -c2-)
[ "$r" = OK ] || { echo "admin password: $r"; exit 1; }
echo "admin password set (SuperUser, _SYSTEM, Admin)"
bash scripts/demo_user.sh

$DC up -d webgateway caddy
echo "$(date -u +%FT%TZ) demo open"
