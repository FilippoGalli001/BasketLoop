#!/usr/bin/env bash
# Online demo only. Creates (or updates) the demo user "sam" and writes webgateway/brief/demo.json, the file that shows
# "Sign in as Sam (demo)" on the page. Without the file (local Docker, IPM) there is no button and no such user.
#
# sam gets the role BasketLoop_Sam: the BasketLoop API (each request runs with the API's application role
# BasketLoop_App) and the IRIS BI dashboard viewer; no Management Portal, no SQL, no SCO API. Every visitor of the
# page can read demo.json, so its password is public by design: it must not be used for anything else.
#
# The password comes from BL_DEMO_PASSWORD in .env (never versioned; letters, digits, - and _, 12 or more).
# Usage, from the repository root with the app running:
#   scripts/demo_user.sh            create or update sam, write demo.json
#   scripts/demo_user.sh --remove   delete sam and demo.json
set -eu
C=${BL_CONTAINER:-basketloop}
F=webgateway/brief/demo.json
iris() { MSYS_NO_PATHCONV=1 docker exec -i "$C" iris session IRIS -U SC | grep -a "^=" | cut -c2-; }

if [ "${1:-}" = "--remove" ]; then
  r=$(printf 'set sc = ##class(BasketLoop.Setup.Install).RemoveDemoUser() write "=", $select(sc:"OK", 1:$system.Status.GetErrorText(sc)), !\nhalt\n' | iris)
  rm -f "$F"
  echo "remove sam: $r; $F removed"
  [ "$r" = OK ]; exit
fi

PW=$(grep '^BL_DEMO_PASSWORD=' .env 2>/dev/null | cut -d= -f2- || true)
if ! printf '%s' "$PW" | grep -Eq '^[A-Za-z0-9_-]{12,}$'; then
  echo "Set BL_DEMO_PASSWORD in .env: letters, digits, - and _, 12 or more"; exit 1
fi
r=$(printf 'set sc = ##class(BasketLoop.Setup.Install).DemoUser("%s") write "=", $select(sc:"OK", 1:$system.Status.GetErrorText(sc)), !\nhalt\n' "$PW" | iris)
if [ "$r" != OK ]; then echo "create sam: $r"; exit 1; fi
printf '{"user": "sam", "password": "%s"}\n' "$PW" > "$F"
echo "sam ready; $F written (the page now shows Sign in as Sam)"
