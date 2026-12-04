#!/usr/bin/env bash
# Reproduces: Scenario Analysis logs a transformation rule that returns an error status as "completed successfully",
# does not mark the run or the option as failed, and evaluates the option on the unchanged snapshot.
# Needs: SCO 2026.1 (1.7.3) with the contest dataset loaded, and Repro.SamRules.cls (next to this script) loaded and
# compiled in the SC namespace, for example:
#   docker cp Repro.SamRules.cls <container>:/tmp/  then in SC:  do $system.OBJ.Load("/tmp/Repro.SamRules.cls", "ck")
# Usage: B=http://localhost:52773/api/SC AUTH=superuser:<password> bash repro.sh
set -u
B="${B:-http://localhost:52773/api/SC}"; AUTH="${AUTH:-SuperUser:SYS}"; T=ReproFailingRule
rule() { echo "{\"name\": \"$1\", \"description\": \"$2\", \"type\": \"ObjectScript\", \"expression\": \"##class(Repro.SamRules).$1()\", \"parameters\": []}"; }
TEMPLATE=$(cat <<EOF
{"name": "$T",
 "transformation": {"name": "${T}Transformations", "rules": [$(rule Works "Changes every product"), $(rule Fails "Returns an error status")]},
 "validation": {"name": "${T}Validations", "rules": [$(rule Accept "Accepts every snapshot")]},
 "impact": {"name": "${T}Impacts", "rules": [$(rule Changed "Products changed")]},
 "transformationValidationRulesMapping": [
   {"transformationRuleName": "Works", "validationRuleNames": ["Accept"]},
   {"transformationRuleName": "Fails", "validationRuleNames": ["Accept"]}]}
EOF
)
echo -n "template: "; curl -s -u "$AUTH" -H "Content-Type: application/json" -X POST -d "$TEMPLATE" "$B/scsam/v1/templates" -o /dev/null -w "HTTP %{http_code}\n"
RUN=$(curl -s -u "$AUTH" -H "Content-Type: application/json" -X POST -d "{\"templateName\": \"$T\", \"contexts\": []}" "$B/scsam/v1/scenarioanalysis")
echo "run: $RUN" | cut -c1-300
ID=$(echo "$RUN" | python -c "import sys, json; d = json.load(sys.stdin); print(d.get('uid') or d.get('id') or d.get('scenarioAnalysisId') or '')")
for i in $(seq 1 40); do
  R=$(curl -s -u "$AUTH" "$B/scsam/v1/scenarioanalysis/$ID")
  ST=$(echo "$R" | python -c "import sys, json; print(json.load(sys.stdin).get('status'))")
  case "$ST" in Complete|Completed|Failed|Error) break ;; esac
  sleep 3
done
echo "$R" | python -c "
import sys, json
d = json.load(sys.stdin)
print('status:', d.get('status'), '| recommendation:', d.get('recommendation'))
for o in d.get('report') or []:
    print('  option', o.get('optionNumber'), o.get('transformationRuleName'), {i['impactName']: i['impactResult'] for i in o.get('impactResultItems') or []},
          '| keys:', sorted(k for k in o if k not in ('impactResultItems',)))"
echo "trace:"; curl -s -u "$AUTH" "$B/scsam/v1/scenarioanalysis/$ID/trace" | python -c "
import sys, json
try:
    d = json.load(sys.stdin)
except Exception:
    print('  (no trace endpoint)'); sys.exit()
items = d if isinstance(d, list) else d.get('items', d.get('trace', []))
for t in items if isinstance(items, list) else []:
    s = json.dumps(t)
    if 'Fails' in s or 'Works' in s: print(' ', s[:300])"
