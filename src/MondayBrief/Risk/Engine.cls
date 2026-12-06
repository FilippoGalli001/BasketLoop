/// Monday Brief risk engine. Finds risks in the data and keeps one RiskItem per risk (custom SCO object). Open risks
/// become SCO issues through KPIs with issueKpi=true on the risk cube; when a risk goes away (Sam acted, or the data
/// changed) it leaves the Open status and SCO closes its issue as noLongerValid.
/// Risk types:
/// - LotAtRisk: a shippable lot with free units leaves the 21-day window before the next pick;
/// - ComponentShortage: the backlog due by today needs more of a component than its free shippable stock. Open only
///   while a decision is possible (some line of the backlog can be served whole from the free stock), otherwise
///   AwaitingSupply, so a decision taken never brings back the same issue;
/// - DockCheckIn: a component is short today and trucks carrying it are past their ETA; subject = the nearest truck.
///   Reminded (not Open) for the rest of the business day after a reminder to its supplier;
/// - HumidityRisk: a storage zone holds sensitive stock and its RH goes above 60% in the next 72 hours (MondayBrief.Humidity).
///   Accepted (not Open) when Sam keeps the stock there, for as long as the first hour above 60% stays the same.
/// SCO's tasks only build SCO's own cubes, so Refresh rebuilds ours and asks SCO to update the KPI issues right away.
/// Episodes: once the issue of a record is closed, SCO never raises another issue for that record (sco-bug-reports
/// #9). A risk that opens again after its issue was closed therefore gets a new record, an episode: the first one has
/// the risk's key as uid (DOCK-PART001), the next ones DOCK-PART001~2, ~3. See Episode().
/// A refresh rebuilds the risk cube from empty: an issue update that reads it meanwhile closes open issues as
/// noLongerValid. Refreshes are therefore serialized (lock), and an open risk whose issue was closed that way (SCO's
/// master task can still hit a rebuild) gets a new episode at the next refresh (Episode, WronglyClosed).
Class MondayBrief.Risk.Engine
{

/// Our cubes, rebuilt on every refresh (cubes on custom objects do not support %SynchronizeCube).
Parameter CUBES = "MBInventoryCube,MBHumidityCube,MBRiskCube";

/// Seconds a refresh waits for the one running in another process (a refresh takes about 2 s).
Parameter LOCKTIMEOUT = 60;

/// KPIs whose issues are updated after a refresh.
Parameter KPIS = "LotsAtRiskToday,ShortageToday,DockCheckInToday,HumidityRiskNext72h";

/// Risk types computed here (open risks of these types that are not found again are resolved).
Parameter TYPES = "LotAtRisk,ComponentShortage,DockCheckIn,HumidityRisk";

/// The shortage issues have no analysis service in their KPI (a KPI cannot name a scenario template): the engine
/// starts their analysis with this BPL host and template.
Parameter SHORTAGEKPI = "ShortageToday";

Parameter SHORTAGEPROCESS = "MondayBriefComponentShortage";

Parameter SHORTAGETEMPLATE = "MBScarceComponents";

/// Recompute every risk, rebuild our cubes and (pIssues=1) update the KPI issues and start the shortage analyses.
/// One refresh at a time: seen on 5/12 at container start, the weather service and the risk service refreshed together,
/// one updated the issues while the other rebuilt the risk cube, and SCO closed the shortage issue as noLongerValid.
ClassMethod Refresh(pIssues As %Boolean = 1) As %Status
{
	lock +^MondayBrief.RiskRefresh:..#LOCKTIMEOUT
	quit:'$test $$$ERROR($$$GeneralError, "Risk refresh: another refresh still running after "_..#LOCKTIMEOUT_" s")
	set sc = $$$OK
	try {
		$$$ThrowOnError(..ComputeRisks(##class(MondayBrief.Clock).Now()))
		for i=1:1:$length(..#CUBES, ",") { $$$ThrowOnError(##class(%DeepSee.Utils).%BuildCube($piece(..#CUBES, ",", i), 0, 0)) }
		if pIssues {
			$$$ThrowOnError(..UpdateIssues())
			$$$ThrowOnError(..StartShortageAnalyses())
			$$$ThrowOnError(..CloseOrphanTasks())
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	// Immediate unlock: a caller inside a transaction (the unit tests) must not hold the lock until it commits.
	lock -^MondayBrief.RiskRefresh#"I"
	quit sc
}

/// Release reservations that can no longer ship, then recompute the risks of every type at pNow. No cube, no issue.
ClassMethod ComputeRisks(pNow As %String) As %Status
{
	set sc = $$$OK
	try {
		$$$ThrowOnError(##class(MondayBrief.Reservations).ReleaseInvalid())
		$$$ThrowOnError(..LotsAtRisk(pNow, .found))
		$$$ThrowOnError(..Shortages(pNow, .found))
		$$$ThrowOnError(..HumidityRisks(pNow, .found))
		// Risks of our types that were not found again are resolved.
		set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID, uid, riskType FROM SC_Data.RiskItem WHERE status <> 'Resolved'")
		while rs.%Next() {
			continue:$data(found(rs.uid))
			continue:(","_..#TYPES_",")'[(","_rs.riskType_",")
			set risk = ##class(SC.Data.RiskItem).%OpenId(rs.ID)
			set risk.status = "Resolved", risk.computedAt = pNow
			$$$ThrowOnError(risk.%Save())
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// Lots at risk: shippable lots with free units that leave the 21-day window before the next pick (one day after the
/// business clock). One RiskItem per lot: uid LOTRISK-<lot uid>, deadline = expiration - 21 days.
ClassMethod LotsAtRisk(pNow As %String, Output found) As %Status
{
	kill found
	set sc = $$$OK
	try {
		set next = $zdatetimeh(pNow, 3), next = ($piece(next, ",") + 1)_","_$piece(next, ",", 2)
		set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid FROM SC_Data.ProductInventory WHERE quantity > 0")
		while rs.%Next() {
			set lotId = rs.uid
			continue:'##class(MondayBrief.Reservations).IsShippable(lotId)
			set free = ##class(MondayBrief.Reservations).Free(lotId)
			continue:free<=0
			set pickBy = ##class(MondayBrief.Reservations).PickBy(lotId)
			continue:pickBy=""
			set h = $zdatetimeh(pickBy, 3)
			continue:($piece(h, ",") > $piece(next, ","))||(($piece(h, ",") = $piece(next, ","))&&($piece(h, ",", 2) > $piece(next, ",", 2)))
			set lot = ##class(MondayBrief.Reservations).OpenByUid("SC.Data.ProductInventory", lotId)
			set risk = ..Episode("LOTRISK-"_lotId, 1), uid = risk.uid
			set risk.riskType = "LotAtRisk", risk.subjectId = lotId, risk.productId = lot.productId
			set risk.siteLocationId = lot.siteLocationId, risk.deadline = pickBy, risk.quantity = free
			set risk.riskValue = $fnumber(free * ##class(MondayBrief.Cube.Util).UnitCost(lot.productId), "", 2)
			set risk.status = "Open", risk.computedAt = pNow
			$$$ThrowOnError(risk.%Save())
			set found(uid) = ""
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// Shortage of today and dock check-in, one risk of each per component short for the backlog due by today.
/// SHORTAGE-<component>: quantity = units short (need - free shippable stock); Open if the oldest-first plan on the
/// free stock still serves a line that uses the component, else AwaitingSupply.
/// DOCK-<component>: subject = nearest overdue truck carrying it, deadline = its expected arrival, quantity = units
/// short; Open, or Reminded if its supplier was reminded on this business day.
ClassMethod Shortages(pNow As %String, ByRef found) As %Status
{
	set sc = $$$OK
	try {
		set today = $piece(pNow, " ", 1), live = ##class(MondayBrief.SAM.LiveTables).%New()
		$$$ThrowOnError(##class(MondayBrief.SAM.Allocation).Demand(today, live, .lines, .avail, .use, .margin, .need))
		$$$ThrowOnError(##class(MondayBrief.SAM.Allocation).Plan("oldest", today, live, .served))
		// Components a decision can still serve: used by a line the oldest-first plan serves.
		set key = ""
		for {
			set key = $order(lines(key), 1, line) quit:key=""
			continue:'$data(served($list(line, 1)))
			set comp = ""
			for { set comp = $order(use($list(line, 2), comp)) quit:comp=""  set decidable(comp) = "" }
		}
		set comp = ""
		for {
			set comp = $order(avail(comp), 1, free) quit:comp=""
			set short = need(comp) - free
			set status = $select($data(decidable(comp)):"Open", 1:"AwaitingSupply")
			set risk = ..Episode(..ShortageUid(comp), status = "Open"), uid = risk.uid
			set risk.riskType = "ComponentShortage", risk.subjectId = comp, risk.productId = comp
			set risk.deadline = today_" 23:59:59", risk.quantity = short
			set risk.status = status, risk.computedAt = pNow
			$$$ThrowOnError(risk.%Save())
			set found(uid) = ""
			$$$ThrowOnError(##class(MondayBrief.Inbound).OverdueTrucks(comp, .trucks))
			continue:'$data(trucks(1), truck)
			set current = ..Current(..DockUid(comp))
			set reminded = $isobject(current) && (current.remindedAt '= "") && ($piece(current.remindedAt, " ", 1) = today)
			set risk = $select(reminded:current, 1:..Episode(..DockUid(comp), 1)), uid = risk.uid
			set risk.riskType = "DockCheckIn", risk.subjectId = $list(truck, 1), risk.productId = comp
			set risk.deadline = $list(truck, 4), risk.quantity = short
			set risk.status = $select(reminded:"Reminded", 1:"Open"), risk.computedAt = pNow
			$$$ThrowOnError(risk.%Save())
			set found(uid) = ""
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// One HUMIDITY-<zone> risk per storage zone with sensitive stock and an hour above 60% RH in the next 72 hours:
/// deadline = first hour above 60%, quantity and value = sensitive stock, productId = its largest component.
ClassMethod HumidityRisks(pNow As %String, ByRef found) As %Status
{
	set sc = $$$OK
	try {
		set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid FROM SC_Data.StorageZone")
		while rs.%Next() {
			set zone = rs.uid
			$$$ThrowOnError(##class(MondayBrief.Humidity).Outlook(zone, pNow, .firstWarn))
			continue:firstWarn=""
			$$$ThrowOnError(##class(MondayBrief.Humidity).SensitiveStock(zone, .units, .value, , .main))
			continue:units<=0
			set key = ##class(MondayBrief.Humidity).RiskUid(zone), current = ..Current(key)
			set accepted = $isobject(current) && (current.status = "Accepted") && (current.deadline = firstWarn)
			set risk = $select(accepted:current, 1:..Episode(key, 1)), uid = risk.uid
			set risk.riskType = "HumidityRisk", risk.subjectId = zone, risk.productId = main
			set risk.siteLocationId = ##class(MondayBrief.Humidity).#SITE, risk.deadline = firstWarn
			set risk.quantity = units, risk.riskValue = $fnumber(value, "", 2)
			set risk.status = $select(accepted:"Accepted", 1:"Open"), risk.computedAt = pNow
			$$$ThrowOnError(risk.%Save())
			set found(uid) = ""
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// The record to write for a risk key. pOpen: the risk is open now. A new episode when the risk opens again (the current
/// episode is not Open) and the current episode's issue is closed; otherwise the current episode (or the first one).
/// A risk that stays Open after a decision keeps its episode: no repeated issue for the same decision (Sam's decision
/// closes the issue as bpl). An Open risk whose issue SCO closed as noLongerValid gets a new episode: the issue KPIs
/// count only Open risks, so that closing came from a KPI update that read the risk cube during a rebuild.
ClassMethod Episode(pKey As %String, pOpen As %Boolean) As SC.Data.RiskItem
{
	set current = ..Current(pKey, .n)
	if '$isobject(current) {
		set risk = ##class(SC.Data.RiskItem).%New(), risk.uid = pKey
		quit risk
	}
	quit:'pOpen current
	if current.status = "Open" {
		quit:'..IssueClosed(current.uid, "noLongerValid") current
	} else {
		quit:'..IssueClosed(current.uid) current
	}
	set risk = ##class(SC.Data.RiskItem).%New(), risk.uid = pKey_"~"_(n + 1)
	quit risk
}

/// True while Monday Brief unit tests run (each test class holds ^MondayBrief.Testing, see MondayBrief.Test.Case). The
/// tests work on the live data in transactions that are rolled back, and SQL reads see uncommitted rows: a refresh
/// during a test would turn the test's rows into real risks and issues (seen on 6/12). The services skip their run.
ClassMethod TestsRunning() As %Boolean
{
	lock +^MondayBrief.Testing:0
	quit:'$test 1
	lock -^MondayBrief.Testing#"I"
	quit 0
}

/// Open risks whose SCO issue was closed as noLongerValid (see Episode); pUids(uid) = "". The next refresh gives each a
/// new episode, so its issue comes back. The risk service checks this every few seconds.
ClassMethod WronglyClosed(Output pUids) As %Integer
{
	kill pUids
	set n = 0
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT r.uid FROM SC_Data.RiskItem r WHERE r.status = 'Open' AND EXISTS "_
		"(SELECT 1 FROM SC_Data.Issue i WHERE i.impactedObjectId = r.uid AND i.status = 'closed' AND i.resolutionType = 'noLongerValid')")
	while rs.%Next() { set pUids(rs.uid) = "", n = n + 1 }
	quit n
}

/// The latest episode of a risk key, "" if there is none. pEpisode = its number (1 for the key itself).
ClassMethod Current(pKey As %String, Output pEpisode As %Integer) As SC.Data.RiskItem
{
	set pEpisode = 0, best = ""
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID, uid FROM SC_Data.RiskItem WHERE uid = ? OR uid %STARTSWITH ?", pKey, pKey_"~")
	while rs.%Next() {
		set n = $select(rs.uid=pKey:1, 1:+$piece(rs.uid, "~", 2))
		if n > pEpisode { set pEpisode = n, best = rs.ID }
	}
	quit $select(best="":"", 1:##class(SC.Data.RiskItem).%OpenId(best))
}

/// True if a closed SCO issue points at this risk record (with pResolution: closed with that resolutionType).
ClassMethod IssueClosed(pUid As %String, pResolution As %String = "") As %Boolean
{
	set sql = "SELECT COUNT(*) AS n FROM SC_Data.Issue WHERE impactedObjectId = ? AND status = 'closed'"
	if pResolution = "" {
		set rs = ##class(%SQL.Statement).%ExecDirect(, sql, pUid)
	} else {
		set rs = ##class(%SQL.Statement).%ExecDirect(, sql_" AND resolutionType = ?", pUid, pResolution)
	}
	quit:'rs.%Next() 0
	quit rs.n > 0
}

ClassMethod ShortageUid(pComponent As %String) As %String
{
	quit "SHORTAGE-"_pComponent
}

ClassMethod DockUid(pComponent As %String) As %String
{
	quit "DOCK-"_pComponent
}

/// True if the decision Sam took on an issue can still be applied: the risk is Open and the issue is not closed
/// (an issue closes by itself as noLongerValid while its BPL waits for Sam in the Workflow inbox).
ClassMethod IsActionable(pRiskUid As %String, pIssueUid As %String, Output pWhy As %String) As %Boolean
{
	set pWhy = ""
	set risk = ##class(MondayBrief.Reservations).OpenByUid("SC.Data.RiskItem", pRiskUid)
	if '$isobject(risk) { set pWhy = "risk "_pRiskUid_" not found" quit 0 }
	if risk.status '= "Open" { set pWhy = "risk "_pRiskUid_" is "_risk.status quit 0 }
	set issue = ##class(MondayBrief.Reservations).OpenByUid("SC.Data.Issue", pIssueUid)
	if $isobject(issue) && (issue.status = "closed") { set pWhy = "issue already closed ("_issue.resolutionType_")" quit 0 }
	quit 1
}

/// Ask SCO to create the issues of new risks and close those of resolved ones now (POST /scbi/v1/kpiissues),
/// instead of waiting for the next run of the master task.
ClassMethod UpdateIssues() As %Status
{
	set sc = $$$OK
	new %response
	set %response = ##class(%CSP.Response).%New()
	for i=1:1:$length(..#KPIS, ",") {
		set result = ##class(scbiAPI.impl).UpdateKpiIssues({"kpi": ($piece(..#KPIS, ",", i))})
		set json = $select($isobject(result):result.%ToJSON(), 1:$get(result))
		if (json [ """Error""") || (json [ """error""") { set sc = $$$ADDSC(sc, $$$ERROR($$$GeneralError, "KPI issues "_$piece(..#KPIS, ",", i)_": "_json)) }
	}
	quit sc
}

/// Start the analysis of every open shortage issue that has none yet: the component shortage BPL, then Scenario
/// Analysis with the scarce-component template on the backlog due by today (POST /scbi/v1/runissueanalysis).
ClassMethod StartShortageAnalyses() As %Status
{
	set sc = $$$OK
	new %response
	set %response = ##class(%CSP.Response).%New()
	set today = $piece(##class(MondayBrief.Clock).Now(), " ", 1)
	set sql = "SELECT i.uid FROM SC_Data.Issue i WHERE i.triggerObjectId = ? AND i.status = 'open' "_
		"AND NOT EXISTS (SELECT 1 FROM SC_Core_Data_Internal.IssueAnalysis a WHERE a.issueId = i.ID)"
	set rs = ##class(%SQL.Statement).%ExecDirect(, sql, ..#SHORTAGEKPI)
	while rs.%Next() {
		set body = {"processName": (..#SHORTAGEPROCESS), "templateName": (..#SHORTAGETEMPLATE), "contexts": [{"parameterName": "shipBy", "value": (today)}]}
		set result = ##class(scbiAPI.impl).RunIssueAnalysis(rs.uid, body)
		set json = $select($isobject(result):result.%ToJSON(), 1:$get(result))
		if (json [ """Error""") || (json [ """error""") { set sc = $$$ADDSC(sc, $$$ERROR($$$GeneralError, "Shortage analysis of "_rs.uid_": "_json)) }
	}
	quit sc
}

/// Workflow tasks left in Sam's inbox by issues that SCO closed as noLongerValid while their BPL waited for Sam
/// (SCO does not close them). Completing the task as cancelled resumes the BPL, which finds the risk no longer open
/// and ends without acting. The analysis keeps the task id in workflowId.
ClassMethod CloseOrphanTasks(Output pClosed As %Integer) As %Status
{
	set sc = $$$OK, pClosed = 0
	try {
		set sql = "SELECT a.workflowId FROM SC_Core_Data_Internal.IssueAnalysis a JOIN SC_Data.Issue i ON i.ID = a.issueId "_
			"WHERE i.status = 'closed' AND i.resolutionType = 'noLongerValid' AND a.status = 'workflow' AND a.workflowId IS NOT NULL"
		set rs = ##class(%SQL.Statement).%ExecDirect(, sql)
		while rs.%Next() {
			set task = ##class(EnsLib.Workflow.TaskResponse).%OpenId(rs.workflowId)
			continue:'$isobject(task)
			continue:task.%TaskStatus.IsComplete
			$$$ThrowOnError(##class(EnsLib.Workflow.Engine).CompleteTask(task, ""))
			set pClosed = pClosed + 1
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

}
