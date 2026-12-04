Scenario Analysis: a transformation rule that returns an error status is logged as "completed successfully", and its option is evaluated on the unchanged snapshot

**Product and version**
- InterSystems Supply Chain Orchestrator Community Edition, image `containers.intersystems.com/intersystems/supplychainorchestrator-community:2026.1-1.7.3`
- `$ZV`: `IRIS for UNIX (Ubuntu Server LTS for x86-64 Containers) 2026.1 (Build 234U) Fri Mar 27 2026 14:07:14 EDT`

**Environment**
Docker Desktop on Windows 11, the image started with a compose file like the one in
`intersystems-community/sco-community-setup-example`, the default password changed. The contest dataset loaded with
`do ##class(SC.Core.Util.DataLoader).LoadData("<dataset folder>/")` in the `SC` namespace (the steps only need the 24
products).

**Steps to reproduce**
```
B=http://localhost:52773/api/SC
AUTH=superuser:<your password>
```
1. Load and compile this class in the `SC` namespace (also at https://github.com/FilippoGalli001/sco-monday-brief/blob/main/bugs/sam-transformation-error/Repro.SamRules.cls): two
   transformation rules, one
   that changes the snapshot and one that returns an error status, a validation that accepts every snapshot, and an
   impact that counts the changed products.
   ```
   Class Repro.SamRules
   {
   ClassMethod Works(samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %Status
   {
   	set rs = snapshot.Query("UPDATE SC_Data.Product SET description = ?", [].%Push("changed by Works"))
   	quit $select(rs.%SQLCODE < 0:$$$ERROR($$$SQLCode, rs.%SQLCODE, rs.%Message), 1:$$$OK)
   }
   ClassMethod Fails(samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %Status
   {
   	quit $$$ERROR($$$GeneralError, "Fails: this transformation could not be applied")
   }
   ClassMethod Accept(samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %Integer
   {
   	quit 1
   }
   ClassMethod Changed(samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %String
   {
   	set rs = snapshot.Query("SELECT COUNT(*) AS n FROM SC_Data.Product WHERE description = ?", [].%Push("changed by Works"))
   	do rs.%Next()
   	quit rs.n
   }
   }
   ```
2. Create a template with the two transformations:
   ```
   curl -u $AUTH -H "Content-Type: application/json" -X POST $B/scsam/v1/templates --data '{"name":"ReproFailingRule",
     "transformation":{"name":"ReproFailingRuleTransformations","rules":[
       {"name":"Works","description":"Changes every product","type":"ObjectScript","expression":"##class(Repro.SamRules).Works()","parameters":[]},
       {"name":"Fails","description":"Returns an error status","type":"ObjectScript","expression":"##class(Repro.SamRules).Fails()","parameters":[]}]},
     "validation":{"name":"ReproFailingRuleValidations","rules":[
       {"name":"Accept","description":"Accepts every snapshot","type":"ObjectScript","expression":"##class(Repro.SamRules).Accept()","parameters":[]}]},
     "impact":{"name":"ReproFailingRuleImpacts","rules":[
       {"name":"Changed","description":"Products changed","type":"ObjectScript","expression":"##class(Repro.SamRules).Changed()","parameters":[]}]},
     "transformationValidationRulesMapping":[
       {"transformationRuleName":"Works","validationRuleNames":["Accept"]},
       {"transformationRuleName":"Fails","validationRuleNames":["Accept"]}]}'
   ```
   (201.)
3. Run it, note the `uid`, and read the result when its status is `Complete`:
   ```
   curl -u $AUTH -H "Content-Type: application/json" -X POST $B/scsam/v1/scenarioanalysis --data '{"templateName":"ReproFailingRule","contexts":[]}'
   curl -u $AUTH $B/scsam/v1/scenarioanalysis/<uid>
   ```
4. Look at the Production event log for the config item `Run Scenario Analysis` (Interoperability > View > Event Log),
   or in SQL: `SELECT ID, Text FROM Ens_Util.Log WHERE Text [ '<uid>' ORDER BY ID`.

Steps 2 and 3 as a script: https://github.com/FilippoGalli001/sco-monday-brief/blob/main/bugs/sam-transformation-error/repro.sh

**Expected**
The error returned by `Fails` stops that option: the run, or at least option 2, is marked as failed with the rule's
error text, and option 2 is not offered as a result. The event log shows the error.

**Actual**
- `status` is `Complete`. The report has two options with nothing that tells them apart:
  `1 Works {"Changed": "24"}` and `2 Fails {"Changed": "0"}`. Option 2 was evaluated on the unchanged copy of the data.
- The event log, in order, for the failing rule:
  ```
  Running transformation Fails
  Running the transformation rule [Fails] with parameters []
  Transformation rule completed successfully
  Running the validation rule [Accept] with parameters []
  Validation rule completed successfully. Validation result is: 1
  Running the impact rule [Changed] with parameters []
  Impact rule completed successfully. Impact result is: 0
  ```
  The error text "Fails: this transformation could not be applied" appears nowhere.
- `GET /scsam/v1/scenarioanalysistrace/<uid>` returns the same report, with no error either.

**Impact**
A transformation that fails is presented as an option that changes nothing. When the scenario analysis runs from an
issue analysis (`runissueanalysis` with `templateName`), that option reaches the person deciding as a normal choice. If
a validation rule happens to reject the unchanged snapshot, the option disappears instead, also without a message. I
met it with a rule whose `snapshot.Query` failed on IRIS SQL syntax (`%EXACT`, which the snapshot's SQL rewriting does
not accept): the option vanished from the issue and the log said "completed successfully".

**Workaround**
Make each rule check its own work and throw, and add a validation rule that rejects a snapshot the transformation did
not change. Read the event log after every run while developing rules.
