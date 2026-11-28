/// Issue analysis for a component short for the backlog due by today (KPI ShortageToday), paired with the
/// MBScarceComponents scenario template: the Monday Brief engine starts it with runissueanalysis (a KPI cannot name a
/// template). SCO runs this BPL first (severity, urgency, root cause, impact), then the scenario analysis, whose
/// options become the issue options. A BPL used together with a template cannot contain Workflow (SCAPI_issue).
Class MondayBrief.BP.ComponentShortageAnalysis Extends Ens.BusinessProcessBPL
{

XData BPL [ XMLNamespace = "http://www.intersystems.com/bpl" ]
{
<process language='objectscript' request='SC.Core.BP.Message.IssueAnalysisRequest' response='Ens.Response' contextsuperclass='SC.Core.BP.IssueContext' height='2000' width='2000' >
<sequence xend='200' yend='500' >
<assign name='issueId' property='context.issueId' value='request.issueId' action='set' xpos='200' ypos='250' />
<assign name='analysisRow' property='context.analysis' value='##class(SC.Core.Data.Internal.IssueAnalysis).%OpenId(request.issueAnalysisId)' action='set' xpos='200' ypos='300' />
<assign name='processName' property='context.analysis.processName' value='request.targetProcess' action='set' xpos='200' ypos='350' />
<code name='analyze' xpos='200' ypos='450' >
<![CDATA[
	set context.analysis.severity = 1
	set context.analysis.urgency = 1
	set rca = "Shippable stock (at least 21 days of shelf life) of a basket component is below what the open store orders due by today still need."
	set impact = "Each option reserves whole baskets from the free stock now, and shows the baskets served today, their margin, and the baskets already late it leaves out."
	set risk = context.getImpactedObject()
	if '$isobject(risk) && $isobject(context.issue) {
		set risk = ##class(MondayBrief.Reservations).OpenByUid("SC.Data.RiskItem", context.issue.impactedObjectId)
	}
	if $isobject(risk) {
		set comp = risk.productId, name = ##class(MondayBrief.Cube.Util).ProductName(comp)
		set today = $piece(##class(MondayBrief.Clock).Now(), " ", 1)
		set sc = ##class(MondayBrief.SAM.Allocation).Demand(today, ##class(MondayBrief.SAM.LiveTables).%New(), .lines, .avail, .use, .margin, .need)
		if sc && $data(avail(comp)) {
			set rca = "Store orders due by "_today_" still need "_need(comp)_" "_name_"; "_avail(comp)_" are shippable and not reserved, so "_(need(comp) - avail(comp))_" are short."
		}
		set sc = ##class(MondayBrief.Inbound).OverdueTrucks(comp, .trucks, .units)
		if sc && $data(trucks(1), first) {
			set n = $order(trucks(""), -1)
			set rca = rca_" "_n_" trucks carrying "_(+units)_" "_name_" are past their ETA; none is confirmed at the dock yet, so they are not counted."
			set impact = impact_" Option C also reminds "_##class(MondayBrief.Cube.Util).SupplierName($list(first, 2))_" about the nearest truck, "_##class(MondayBrief.Cube.Util).ShortId($list(first, 1))_" ("_$list(first, 5)_" "_name_", ETA "_$list(first, 3)_")."
		}
	}
	set context.analysis.rootCauseAnalysis = rca
	set context.analysis.impactAnalysis = impact
	set sc = context.saveAnalysisToIssue()
	$$$LOGINFO("ComponentShortageAnalysis saveAnalysisToIssue: "_$system.Status.GetErrorText(sc))
]]>
</code>
</sequence>
</process>
}

}
