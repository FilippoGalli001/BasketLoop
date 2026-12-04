Issue KPIs: a KPI whose description is longer than 128 characters never creates issues, and `kpiissues` reports no error

**Product and version**
- InterSystems Supply Chain Orchestrator Community Edition, image `containers.intersystems.com/intersystems/supplychainorchestrator-community:2026.1-1.7.3`
- `$ZV`: `IRIS for UNIX (Ubuntu Server LTS for x86-64 Containers) 2026.1 (Build 234U) Fri Mar 27 2026 14:07:14 EDT`

**Environment**
Docker Desktop on Windows 11, the image started with a compose file like the one in
`intersystems-community/sco-community-setup-example`, the default password changed. The contest dataset loaded with
`do ##class(SC.Core.Util.DataLoader).LoadData("<dataset folder>/")` in the `SC` namespace, and the cubes built.
Any data that gives an issue KPI a few records works; the steps use 27 supply shipments of the contest dataset that are
not delivered and expected later than requested.

**Steps to reproduce**
```
B=http://localhost:52773/api/SC
AUTH=superuser:<your password>
```
1. Define an issue KPI whose description has exactly 128 characters:
   ```
   curl -u $AUTH -H "Content-Type: application/json" -X POST $B/scbi/v1/kpi/definitions --data '{
     "name":"ReproDescription128","label":"ReproDescription128",
     "description":"Supply shipments not arrived yet whose estimated arrival is later than the requested date, one issue for each shipment..........",
     "type":"DeepSee","baseObject":"SupplyShipment","status":"Active","watchingThreshold":5,"warningThreshold":10,"issueKpi":true,
     "deepseeKpiSpec":{"namespace":"SC","cube":"SupplyShipmentCube","kpiMeasure":"%COUNT","valueType":"raw",
       "kpiConditions":["[actualTimeOfArrival].[H1].[value].&[<null>]","[estimatedVsRequestedDelivery].[H1].[status].&[Late]"],
       "kpiDimensions":[{"name":"supplier","label":"Supplier","cubeDimension":"[supplier].[H1].[name]"}]}}'
   ```
2. Ask SCO to create its issues, and count them:
   ```
   curl -u $AUTH -H "Content-Type: application/json" -X POST $B/scbi/v1/kpiissues --data '{"kpi":"ReproDescription128"}'
   ```
3. Repeat steps 1 and 2 with the name `ReproDescription129` and the same description plus one character (129).

The same steps as a script: https://github.com/FilippoGalli001/sco-monday-brief/blob/main/bugs/kpi-description-over-128/repro.sh

**Expected**
The same result for both KPIs: 27 issues. Or, if 128 characters is a limit, the KPI definition API refuses the longer
description, or `kpiissues` reports why it created nothing. The KPI API page does not mention a length limit for
`description`.

**Actual**
- 128 characters: `{"kpi":"ReproDescription128","totalImpactedRecords":27,"newIssue":27,"existIssue":0,"closedIssue":0}`, and the 27
  issues exist, each with the KPI description as its `description`.
- 129 characters: the definition is accepted (HTTP 200), `GET /scbi/v1/kpi/values/ReproDescription129` returns 27 like
  the other KPI, but `kpiissues` answers
  `{"kpi":"ReproDescription129","totalImpactedRecords":27,"newIssue":0,"existIssue":0,"closedIssue":0}` and no issue is
  created. No error in the answer. The same happens on every later run and in `SC_MasterTask`.

The cause looks like a length mismatch: `SC.Core.Analytics.KPI.KpiDefinition.description` has `MAXLEN` 512, and SCO copies
it into `SC.Data.Issue.description`, which has `MAXLEN` 128, so saving each issue fails and nothing is counted.

**Impact**
An issue KPI looks healthy (definition saved, value correct) but never raises an issue, and the only trace is
`newIssue: 0` next to `totalImpactedRecords: 27`. I lost time on two issue KPIs with descriptions of 226 and 168
characters before finding it.

**Workaround**
Keep the description of an issue KPI at 128 characters or less. My install now refuses longer descriptions before it
calls the KPI API.
