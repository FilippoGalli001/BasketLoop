/// Issue analysis for scarce Christmas components, paired with the MBScarceComponents scenario template.
/// SCO runs this BPL first (severity, urgency, root cause, impact), then the scenario analysis, whose options
/// become the issue options. A BPL used together with a template cannot contain Workflow (SCAPI_issue).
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
	set context.analysis.rootCauseAnalysis = "Shippable stock (at least 21 days of shelf life) of one or more basket components is below what the open store orders due by Christmas still need."
	set context.analysis.impactAnalysis = "Each option shows the baskets served by the ship-by date, their margin, and the baskets already late that it leaves out."
	set sc = context.saveAnalysisToIssue()
	$$$LOGINFO("ComponentShortageAnalysis saveAnalysisToIssue: "_$system.Status.GetErrorText(sc))
]]>
</code>
</sequence>
</process>
}

}
