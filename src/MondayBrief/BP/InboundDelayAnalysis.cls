/// PoC (block C): SCO issue analysis for a late inbound shipment, with a Workflow step where Sam picks an option.
/// Flow: runissueanalysis -> this BPL -> analysis + options saved -> Workflow task -> completeissueworkflow ->
/// action -> WorkflowActionStatus.
Class MondayBrief.BP.InboundDelayAnalysis Extends Ens.BusinessProcessBPL
{

/// Workflow role / production host that receives the decision task.
Parameter WORKFLOWROLE = "MondayBrief Sam";

XData BPL [ XMLNamespace = "http://www.intersystems.com/bpl" ]
{
<process language='objectscript' request='SC.Core.BP.Message.IssueAnalysisRequest' response='Ens.Response' contextsuperclass='SC.Core.BP.IssueContext' height='2000' width='2000' >
<context>
<property name='selectedOption' type='%String' instantiate='0' >
<parameters>
<parameter name='MAXLEN'  value='50' />
</parameters>
</property>
<property name='actionStatus' type='%Status' instantiate='0' />
</context>
<sequence xend='200' yend='1000' >
<assign name='issueId' property='context.issueId' value='request.issueId' action='set' xpos='200' ypos='250' />
<!-- Setting issueId gives the context a NEW, unsaved analysis object. saveAnalysisToIssue() only persists the
     analysis row created by runissueanalysis, so open that row explicitly (verified on 1.7.3, 27/11/2026). -->
<assign name='analysisRow' property='context.analysis' value='##class(SC.Core.Data.Internal.IssueAnalysis).%OpenId(request.issueAnalysisId)' action='set' xpos='200' ypos='300' />
<assign name='processName' property='context.analysis.processName' value='request.targetProcess' action='set' xpos='200' ypos='350' />
<code name='analyze' xpos='200' ypos='450' >
<![CDATA[
	set shipment = context.getImpactedObject()
	set uid = $select($isobject(shipment):shipment.uid, 1:"?")
	set context.analysis.severity = 2
	set context.analysis.urgency = 3
	set context.analysis.rootCauseAnalysis = "PoC: shipment "_uid_" is expected after the requested date."
	set context.analysis.impactAnalysis = "PoC: impact not computed yet."
	do context.createNewScenario()
	set context.newScenario.optionNumber = "A"
	set context.newScenario.optionName = "Wait"
	set context.newScenario.description = "Keep the current plan."
	set context.newScenario.costImpact = 0
	set context.newScenario.timeImpact = 0
	set context.newScenario.feasibility = 5
	set context.newScenario.recommended = 0
	do context.addScenarioToAnalysis()
	do context.createNewScenario()
	set context.newScenario.optionNumber = "B"
	set context.newScenario.optionName = "Expedite"
	set context.newScenario.description = "Ask the supplier to expedite."
	set context.newScenario.costImpact = 150
	set context.newScenario.timeImpact = -2
	set context.newScenario.feasibility = 3
	set context.newScenario.recommended = 1
	do context.addScenarioToAnalysis()
	set sc = context.saveWorkflowAnalysisToIssue()
	$$$LOGINFO("saveWorkflowAnalysisToIssue: "_$system.Status.GetErrorText(sc))
]]>
</code>
<call name='askSam' target='MondayBrief Sam' async='1' xpos='200' ypos='550' >
<request type='EnsLib.Workflow.TaskRequest' >
<assign property='callrequest.%Actions' value='"A,B"' action='set' />
<assign property='callrequest.%Subject' value='"Late inbound shipment: choose an option"' action='set' />
<assign property='callrequest.%Message' value='context.analysis.rootCauseAnalysis' action='set' />
</request>
<response type='EnsLib.Workflow.TaskResponse' >
<assign property='context.selectedOption' value='callresponse.%Action' action='set' />
</response>
</call>
<sync name='waitSam' calls='askSam' type='all' xpos='200' ypos='650' />
<code name='act' xpos='200' ypos='750' >
<![CDATA[
	// context.issueId is empty after the Workflow wait (the context is reloaded); request.issueId survives.
	$$$LOGINFO("PoC action for option "_context.selectedOption_" on issue "_request.issueId)
	set context.actionStatus = $$$OK
	set sc = ##class(SC.Core.Util.IssueUtil).WorkflowActionStatus(request.issueId, context.actionStatus)
	$$$LOGINFO("WorkflowActionStatus: "_$system.Status.GetErrorText(sc))
]]>
</code>
</sequence>
</process>
}

}
