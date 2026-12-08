/// What the BasketLoop page shows, in one call (GET /api/basketloop/v1/brief), and Sam's actions from it.
/// Everything comes from SCO: KPI values (SC.Core.API.KPI.KpiApiImpl, scbiAPI), issues with their analysis and options,
/// Scenario Analysis reports (samAPI), and decisions go through SCO's completeissueworkflow. Nothing is computed here
/// that SCO does not already hold.
Class BasketLoop.Brief
{

/// Date of the data snapshot (the contest dataset stops on Friday 11 Dec 2026).
Parameter SNAPSHOT = "2026-12-11";

/// KPIs on the top row, in order. All four are "higher is worse".
Parameter KPIS = "ExpiringInventoryShare,LateSalesOrders,SupplierLateVsCommitted,ZoneHumidityNext72h";

/// Issue KPIs, one decision card each, in order.
Parameter DECISIONS = "LotsAtRiskToday,ShortageToday,DockCheckInToday,HumidityRiskNext72h";

/// Production host of the weather service (its Mode setting is the weather mode).
Parameter WEATHER = "BasketLoop Weather";

/// pResult = {clock, snapshotDate, weatherMode, weather, portal, kpis: [...], decisions: [...], items: [components for
/// the lot API]}.
ClassMethod State(Output pResult As %DynamicObject) As %Status
{
	set sc = $$$OK
	try {
		// SCO's API code writes its status into %response: a private one keeps ours clean. A %request is needed too,
		// but SCO's KPI code dumps a bare %CSP.Request to the output (seen on 28/11), which inside REST would end up
		// in our response: inside a REST request the real one is used.
		new %response
		set %response = ##class(%CSP.Response).%New()
		if '$isobject($get(%request)) { new %request  set %request = ##class(%CSP.Request).%New() }
		set pResult = {"clock": (##class(BasketLoop.Clock).Now()), "snapshotDate": (..#SNAPSHOT), "weatherMode": (..WeatherMode()), "weather": (##class(BasketLoop.Humidity).LastImport()), "kpis": [], "decisions": [], "items": []}
		do pResult.%Set("portal", ..PortalAllowed($username), "boolean")
		set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, name FROM SC_Data.Product WHERE uid %STARTSWITH 'PART' ORDER BY uid")
		while rs.%Next() { do pResult.items.%Push({"id": (rs.uid), "name": (rs.name)}) }
		for i=1:1:$length(..#KPIS, ",") { do pResult.kpis.%Push(..Kpi($piece(..#KPIS, ",", i))) }
		for i=1:1:$length(..#DECISIONS, ",") {
			set card = ..Decision($piece(..#DECISIONS, ",", i))
			do:$isobject(card) pResult.decisions.%Push(card)
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// One KPI: label, exact value (for percentages: raw / base, since SCO shows the whole percent rounded up), the value
/// SCO shows, thresholds and level (ok, watching, warning).
ClassMethod Kpi(pName As %String) As %DynamicObject
{
	set def = ##class(SC.Core.API.KPI.KpiApiImpl).GetKpiDefinitionByName(pName)
	set out = {"name": (pName), "label": ($select($isobject(def):def.label, 1:pName)), "unit": ""}
	set values = ..KpiValues(pName)
	set v = $select($isobject(values):values.%Get(0), 1:"")
	quit:'$isobject(v) out
	set out.scoValue = v.value, value = v.value
	if $isobject(v.details) && (+v.details.baseValue '= 0) {
		set value = $fnumber(100 * v.details.rawValue / v.details.baseValue, "", 1), out.unit = "%"
		set out.raw = v.details.rawValue, out.base = v.details.baseValue
	}
	set:pName="ZoneHumidityNext72h" out.unit = "% RH"
	set out.value = +value
	if $isobject(def) {
		set out.watching = def.watchingThreshold, out.warning = def.warningThreshold
		set out.level = $select((def.warningThreshold'="")&&(value>=def.warningThreshold):"warning", (def.watchingThreshold'="")&&(value>=def.watchingThreshold):"watching", 1:"ok")
	}
	quit out
}

/// KPI values as SCO computes them for GET /scbi/v1/kpi/values (same MDX construction and response), without the
/// request-filter parsing of scbiAPI.impl.GetKpiValue, which dumps %request to the output (28/11) and would end up in
/// our REST response. [{label, value, details: {rawValue, baseValue}}].
ClassMethod KpiValues(pName As %String) As %DynamicArray
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID FROM SC_Core_Analytics_KPI.KpiDefinition WHERE name = ?", pName)
	quit:'rs.%Next() ""
	set def = ##class(SC.Core.Analytics.KPI.KpiDefinition).%OpenId(rs.ID)
	set dims = ##class(%ListOfDataTypes).%New(), vals = ##class(%ListOfDataTypes).%New()
	set result = ##class(SC.Core.API.KPI.KpiApiImpl).ExecuteMdxQuery(##class(SC.Core.API.KPI.KpiApiImpl).ConstructKpiValueMdx(def, 0, dims, vals))
	quit:'$isobject(result) ""
	// A raw KPI takes no base ("": an empty array makes SCO divide by zero, seen on 28/11).
	set base = ""
	if def.deepseeKpiSpec.valueType = "percentage" {
		set rb = ##class(SC.Core.API.KPI.KpiApiImpl).ExecuteMdxQuery(##class(SC.Core.API.KPI.KpiApiImpl).constructKpiValueBaseMdx(def, 0, dims, vals))
		do:$isobject(rb) ##class(SC.Core.API.KPI.KpiApiImpl).ExtractKpiValueToArray(rb, .base)
	}
	quit ##class(SC.Core.API.KPI.KpiApiImpl).ConstructKpiValueResponse(result, base)
}

/// The latest issue of an issue KPI, as a decision card: status, root cause, impact, options; for a Scenario Analysis
/// issue also the impacts of each option. "" if the KPI has no issue.
ClassMethod Decision(pKpi As %String) As %DynamicObject
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT TOP 1 ID FROM SC_Data.Issue WHERE triggerObjectId = ? ORDER BY ID DESC", pKpi)
	quit:'rs.%Next() ""
	set issue = ##class(SC.Data.Issue).%OpenId(rs.ID)
	set def = ##class(SC.Core.API.KPI.KpiApiImpl).GetKpiDefinitionByName(pKpi)
	set card = {"kpi": (pKpi), "title": ($select($isobject(def):def.label, 1:pKpi)), "issueId": (issue.uid), "status": (issue.status), "resolutionType": (issue.resolutionType), "resolutionNote": (issue.resolutionNote), "riskId": (issue.impactedObjectId), "options": []}
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT TOP 1 ID FROM SC_Core_Data_Internal.IssueAnalysis WHERE issueId = ? ORDER BY ID DESC", issue.%Id())
	if rs.%Next() {
		set a = ##class(SC.Core.Data.Internal.IssueAnalysis).%OpenId(rs.ID)
		set card.analysisStatus = a.status, card.rootCause = a.rootCauseAnalysis, card.impact = a.impactAnalysis, card.actionTaken = a.actionTaken
		for i=1:1:a.scenarios.Count() {
			set o = a.scenarios.GetAt(i)
			set opt = {"number": (o.optionNumber), "name": (o.optionName), "description": (o.description), "supportingData": (o.supportingData), "costImpact": (o.costImpact)}
			do opt.%Set("recommended", +o.recommended, "boolean")
			do card.options.%Push(opt)
		}
		if a.scenarioAnalysisId '= "" { set card.scenario = ..Scenario(a.scenarioAnalysisId) }
	}
	set risk = ##class(BasketLoop.Reservations).OpenByUid("SC.Data.RiskItem", issue.impactedObjectId)
	if $isobject(risk) { set card.riskStatus = risk.status }
	quit card
}

/// Impacts of every option of a Scenario Analysis: [{rule, baskets, margin, lateBasketsLeftOut, recommended}].
ClassMethod Scenario(pId As %String) As %DynamicObject
{
	set out = {"id": (pId), "options": []}
	set r = ##class(SC.Core.Analytics.SAM.samAPI.impl).GetScenarioAnalysisById(pId)
	quit:'$isobject(r) out
	set out.status = r.status
	// While the analysis runs there is no report yet: GET /brief answered 500 for a few seconds after every Reset
	// (<INVALID OREF>, seen on 8/12 in the load test of the online demo).
	quit:'$isobject(r.report) out
	set iter = r.report.%GetIterator()
	while iter.%GetNext(, .item) {
		set rule = ##class(SC.Core.Analytics.SAM.samAPI.impl).GetTransformationRuleByName(item.transformationRuleName)
		set opt = {"rule": (item.transformationRuleName), "description": ($select($isobject(rule):rule.description, 1:""))}
		set it2 = item.impactResultItems.%GetIterator()
		while it2.%GetNext(, .impact) { do opt.%Set(impact.impactName, +impact.impactResult) }
		do opt.%Set("recommended", (item.snapshotId = r.recommendation), "boolean")
		do out.options.%Push(opt)
	}
	quit out
}

/// Sam's choice on an issue, through SCO (POST /scbi/v1/completeissueworkflow/{issueId}). pCode = HTTP status SCO gives.
ClassMethod Decide(pIssueId As %String, pOption As %String, Output pResult As %DynamicObject, Output pCode As %Integer) As %Status
{
	new %response, %request
	set %response = ##class(%CSP.Response).%New(), %request = ##class(%CSP.Request).%New()
	// SCO may write to the current device while it completes the workflow: for the demo user, "[ERROR-IGNORE] ERROR
	// #5540: SQLCODE: -99 ... on drop view SAM...." (seen on 7/12). Inside a REST request that text went before our JSON
	// and the page could not read the answer. Whatever SCO writes goes to a temporary file and then to the Event Log.
	set io = $io, file = ##class(%Library.File).TempFilename("txt"), sc = $$$OK
	open file:"WNS":2
	if '$test { quit $$$ERROR($$$GeneralError, "Cannot open "_file) }
	use file
	try {
		set pResult = ##class(SC.Core.API.KPI.IssueApiImpl).CompleteWorkflow(pIssueId, {"comment": "Decided in BasketLoop", "selectedOption": (pOption)}, .pCode)
	} catch ex {
		set sc = ex.AsStatus()
	}
	use io
	close file
	set out = ##class(%Stream.FileCharacter).%New()
	if out.LinkToFile(file) {
		set text = $zstrip($translate(out.Read(30000), $char(13, 10), "  "), "<>W")
		do:text'="" ##class(Ens.Util.Log).LogWarning($classname(), "Decide", "Issue "_pIssueId_", option "_pOption_": SCO wrote "_text)
	}
	kill out
	do ##class(%Library.File).Delete(file)
	quit:'sc sc
	set:'$isobject(pResult) pResult = {"message": ($get(pResult))}
	set:$get(pCode)="" pCode = 200
	quit $$$OK
}

/// Whether the user may open the Management Portal pages the page links to (Workflow inbox, Messages and Visual Trace):
/// Use on %Ens_Portal in the user's own roles. Not $roles: inside the REST web app it also holds the application role
/// BasketLoop_App. The demo user sam has no portal, so the page hides those links for him.
ClassMethod PortalAllowed(pUser As %String) As %Boolean
{
	quit ''$system.Security.CheckUserPermission(pUser, "%Ens_Portal", "U")
}

/// Weather mode: the Mode setting of the weather service (replay if not set).
ClassMethod WeatherMode() As %String
{
	set mode = ##class(BasketLoop.Setup.Production).GetSetting(..#WEATHER, "Host", "Mode")
	quit $select(mode="":"replay", 1:mode)
}

/// Switch the weather mode. Updating the item restarts the service, which fetches the weather right away.
ClassMethod SetWeatherMode(pMode As %String) As %Status
{
	quit:'$listfind($listbuild("replay", "historical", "live"), pMode) $$$ERROR($$$GeneralError, "Unknown weather mode "_pMode)
	set settings("Host:Mode") = pMode, settings("Adapter:CallInterval") = 3600
	quit ##class(BasketLoop.Setup.Production).AddItem(..#WEATHER, "BasketLoop.Weather.Service", 1, 1, .settings)
}

}
