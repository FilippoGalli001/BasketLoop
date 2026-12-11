#!/usr/bin/env bash
# End-to-end check of the BasketLoop REST API (/api/basketloop/v1) on a fresh container of the built image
# (docker compose up --force-recreate). Run from the repository root after "docker compose build".
# Expected numbers: scripts/reference_next_lot.py.
set -u
P=${BL_WEB_PORT:-$(grep -s '^BL_WEB_PORT=' .env | cut -d= -f2 | tr -d '\r')}; P=${P:-52773}; A="http://localhost:$P/api/basketloop/v1"; FAIL=0
ok() { if [ "$2" = "$3" ]; then echo "PASS $1 ($2)"; else echo "FAIL $1: got '$2', expected '$3'"; FAIL=1; fi; }
sql() { MSYS_NO_PATHCONV=1 docker exec -i basketloop iris session IRIS -U SC <<EOS 2>/dev/null | grep "^=" | cut -c2-
set rs = ##class(%SQL.Statement).%ExecDirect(, "$1")
while rs.%Next() { write "=", rs.%GetData(1), ! }
halt
EOS
}
get() { curl -s -u SuperUser:SYS "$A$1"; }
code() { curl -s -o /dev/null -w "%{http_code}" -u SuperUser:SYS "$@"; }
json() { python -P -c "import sys, json; d = json.load(sys.stdin); print($1)"; }

docker compose up -d --force-recreate > /dev/null 2>&1
for i in $(seq 1 40); do [ "$(code "$A/picklist")" = 200 ] && break; sleep 3; done

ok "spec version" "$(get /_spec | json "d.get('swagger')")" 2.0
ok "spec paths (9 + /baskets and /humidity)" "$(get /_spec | json "len(d['paths'])")" 11
ok "autodocs UI (no auth needed, DPI-I-767)" "$(curl -s -o /dev/null -w "%{http_code}" "$A/docs/")" 200
ok "autodocs HTML content-type" "$(curl -s -o /dev/null -w "%{content_type}" "$A/docs/" | grep -qi 'text/html' && echo ok || echo bad)" ok
ok "autodocs live openapi.json" "$(curl -s "$A/docs/openapi.json" | json "d['swagger'], d['x-autodocs']['mode'], len(d['paths'])")" "2.0 spec-first 11"
ok "autodocs examples and link from the spec" "$(curl -s "$A/docs/openapi.json" | json "d['paths']['/lots/next']['get']['parameters'][0]['x-example'], d['externalDocs']['url']")" "PART004 /brief/"
ok "no password -> 401" "$(curl -s -o /dev/null -w "%{http_code}" "$A/lots/next?item=PART004")" 401
ok "read-only BI user -> 401 (resource BasketLoop_API)" "$(curl -s -o /dev/null -w "%{http_code}" -u bi:bi-readonly "$A/brief")" 401
ok "next PART004" "$(get "/lots/next?item=PART004" | json "d['lot']['lotId'][:8], d['lot']['free'], len(d['skippedLots'])")" "7c6c1fec 93 5"
ok "next PART004 shipping Tuesday" "$(get "/lots/next?item=PART004&shipDate=2026-12-15" | json "d['lot']['lotId'][:8]")" 258f96f8
ok "unknown item -> 404" "$(code "$A/lots/next?item=NOPE")" 404
ok "ship date before the business date -> 400" "$(code "$A/lots/next?item=PART004&shipDate=2026-12-13")" 400

# A PROD001 line due by today (its basket uses no scarce component): reserve it whole, then release it.
LINE=$(sql "SELECT TOP 1 l.uid FROM SC_Data.SalesOrderLine l JOIN SC_Data.SalesOrder o ON o.uid = l.salesOrderId WHERE o.orderStatus = 'Open' AND l.productId = 'PROD001' AND l.status <> 'Reserved' AND o.requestedShipDate <= '2026-12-14 23:59:59' ORDER BY o.requestedShipDate")
BODY="{\"salesOrderLineId\":\"$LINE\"}"
ok "reserve a basket -> 201" "$(code -H Content-Type:application/json -X POST -d "$BODY" "$A/reservations")" 201
ok "every component of the basket on the pick list" "$(get /picklist | json "len({l['componentId'] for l in d['lines']})")" "$(sql "SELECT COUNT(*) FROM SC_Data.BOM WHERE productId = 'PROD001'")"
ok "same line again -> 409" "$(code -H Content-Type:application/json -X POST -d "$BODY" "$A/reservations")" 409
ok "release -> 200" "$(code -X DELETE "$A/reservations/$LINE")" 200
ok "pick list empty again" "$(get /picklist | json "d['count']")" 0
ok "release again -> 404" "$(code -X DELETE "$A/reservations/$LINE")" 404

# The same line twice at the same moment (seen on 11/12 before the reservation lock: 201 and 201, the basket reserved
# twice). Expected: one 201, one 409, and as many reservations as the components of the 201 answer.
T=$(mktemp -d)
for k in 1 2; do curl -s -o "$T/$k.json" -w "%{http_code}\n" -u SuperUser:SYS -H Content-Type:application/json -X POST -d "$BODY" "$A/reservations" > "$T/$k.code" & done; wait
ok "same line twice at once -> one 201, one 409" "$(sort "$T"/*.code | paste -sd ' ' -)" "201 409"
W=$(grep -l 201 "$T"/*.code | head -1); W=${W%.code}.json
ok "same line twice at once -> the basket reserved once" "$(sql "SELECT COUNT(*) FROM SC_Data.Reservation WHERE salesOrderLineId = '$LINE' AND status = 'Reserved'")" "$(json "len(d['components'])" < "$W" 2>&1)"
ok "release -> 200" "$(code -X DELETE "$A/reservations/$LINE")" 200
ok "pick list empty again" "$(get /picklist | json "d['count']")" 0
rm -rf "$T"

[ $FAIL = 0 ] && echo "API E2E PASSED" || { echo "API E2E FAILED"; exit 1; }
