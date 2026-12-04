#!/usr/bin/env bash
# Reproduces: a KPI whose description is longer than 128 characters is accepted, has a value, but
# POST /scbi/v1/kpiissues never creates its issues (newIssue 0, existIssue 0, no error).
# Needs: SCO 2026.1 (1.7.3) with the contest dataset loaded and the cubes built.
# Usage: B=http://localhost:52773/api/SC AUTH=superuser:<password> bash repro.sh
set -u
B="${B:-http://localhost:52773/api/SC}"; AUTH="${AUTH:-SuperUser:SYS}"
DESC128=$(python3 -c "print(('Supply shipments not arrived yet whose estimated arrival is later than the requested date, one issue for each shipment' + '.' * 200)[:128])" 2>/dev/null || python -c "print(('Supply shipments not arrived yet whose estimated arrival is later than the requested date, one issue for each shipment' + '.' * 200)[:128])")
DESC129="${DESC128}."
kpi() {  # name, description
  cat <<EOF
{"name": "$1", "label": "$1", "description": "$2", "type": "DeepSee", "baseObject": "SupplyShipment",
 "status": "Active", "watchingThreshold": 5, "warningThreshold": 10, "issueKpi": true,
 "deepseeKpiSpec": {"namespace": "SC", "cube": "SupplyShipmentCube", "kpiMeasure": "%COUNT", "valueType": "raw",
  "kpiConditions": ["[actualTimeOfArrival].[H1].[value].&[<null>]", "[estimatedVsRequestedDelivery].[H1].[status].&[Late]"],
  "kpiDimensions": [{"name": "supplier", "label": "Supplier", "cubeDimension": "[supplier].[H1].[name]"}]}}
EOF
}
for n in 128 129; do
  name="ReproDescription$n"; desc=$([ $n = 128 ] && echo "$DESC128" || echo "$DESC129")
  echo "== KPI $name, description of ${#desc} characters"
  curl -s -u "$AUTH" -X DELETE "$B/scbi/v1/kpi/definitions/$name" > /dev/null
  echo -n "create:    "; curl -s -u "$AUTH" -H "Content-Type: application/json" -X POST -d "$(kpi "$name" "$desc")" "$B/scbi/v1/kpi/definitions" -o /dev/null -w "HTTP %{http_code}\n"
  echo -n "value:     "; curl -s -u "$AUTH" "$B/scbi/v1/kpi/values/$name"; echo
  echo -n "kpiissues: "; curl -s -u "$AUTH" -H "Content-Type: application/json" -X POST -d "{\"kpi\": \"$name\"}" "$B/scbi/v1/kpiissues"; echo
  echo -n "issues of this KPI: "; curl -s -u "$AUTH" "$B/scdata/v1/issues" | python -c "import sys, json; d = json.load(sys.stdin); items = d if isinstance(d, list) else d.get('items', []); print(sum(1 for i in items if i.get('triggerObjectId') == '$name'))"
done
