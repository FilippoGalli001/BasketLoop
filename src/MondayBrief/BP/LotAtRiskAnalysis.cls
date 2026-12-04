/// Issue analysis for a lot that leaves the 21-day shelf-life window before the next pick (KPI LotsAtRiskToday).
/// Writes root cause, impact and two options, waits for Sam in the Workflow inbox, then acts:
/// 1 = pick today (reserve the lot on the oldest open orders whose baskets can be assembled now),
/// 2 = send the lot to clearance. Then it closes the issue and refreshes the risks.
Class MondayBrief.BP.LotAtRiskAnalysis Extends Ens.BusinessProcessBPL
{

XData BPL [ XMLNamespace = "http://www.intersystems.com/bpl" ]
{
<process language='objectscript' request='SC.Core.BP.Message.IssueAnalysisRequest' response='Ens.Response' contextsuperclass='SC.Core.BP.IssueContext' height='2000' width='2000' >
<context>
<property name='selectedOption' type='%String' instantiate='0' >
<parameters>
<parameter name='MAXLEN'  value='50' />
</parameters>
</property>
<property name='lotId' type='%String' instantiate='0' >
<parameters>
<parameter name='MAXLEN'  value='100' />
</parameters>
</property>
<property name='riskUid' type='%String' instantiate='0' >
<parameters>
<parameter name='MAXLEN'  value='120' />
</parameters>
</property>
<property name='actionStatus' type='%Status' instantiate='0' />
</context>
<sequence xend='200' yend='1000' >
<assign name='issueId' property='context.issueId' value='request.issueId' action='set' xpos='200' ypos='250' />
<!-- Open the analysis row created by runissueanalysis: setting issueId alone gives an unsaved analysis (DEVLOG §6). -->
<assign name='analysisRow' property='context.analysis' value='##class(SC.Core.Data.Internal.IssueAnalysis).%OpenId(request.issueAnalysisId)' action='set' xpos='200' ypos='300' />
<assign name='processName' property='context.analysis.processName' value='request.targetProcess' action='set' xpos='200' ypos='350' />
<code name='analyze' xpos='200' ypos='450' >
<![CDATA[
	set risk = context.getImpactedObject()
	if '$isobject(risk) && $isobject(context.issue) {
		set risk = ##class(MondayBrief.Reservations).OpenByUid("SC.Data.RiskItem", context.issue.impactedObjectId)
	}
	if $isobject(risk) {
		set context.lotId = risk.subjectId, context.riskUid = risk.uid
		set name = ##class(MondayBrief.Cube.Util).ProductName(risk.productId)
		set sc = ##class(MondayBrief.Reservations).ReserveForLot(context.lotId, "", 1, .plan)
		set context.analysis.severity = 1
		set context.analysis.urgency = 1
		set context.analysis.rootCauseAnalysis = (+risk.quantity)_" units of "_name_" (lot "_##class(MondayBrief.Cube.Util).ShortId(context.lotId)_") leave the 21-day shelf-life window at "_$piece(risk.deadline, " ", 2)_" on "_$piece(risk.deadline, " ", 1)_". After that they cannot ship to stores."
		set context.analysis.impactAnalysis = "Picking today: "_plan.units_" units go into "_plan.baskets_" baskets on open orders due "_plan.firstDue_" to "_plan.lastDue_", baskets that can be assembled now. Otherwise $"_$fnumber(risk.riskValue, ",", 2)_" of stock goes to clearance."
		do context.createNewScenario()
		set context.newScenario.optionNumber = "1"
		set context.newScenario.optionName = "Pick today"
		set context.newScenario.description = "Reserve the lot on the oldest open orders whose baskets can be assembled now (whole basket, first-expiring lots), to pick before "_$piece(risk.deadline, " ", 2)_"."
		set context.newScenario.costImpact = 0
		set context.newScenario.timeImpact = 0
		set context.newScenario.feasibility = 5
		set context.newScenario.recommended = 1
		do context.addScenarioToAnalysis()
		do context.createNewScenario()
		set context.newScenario.optionNumber = "2"
		set context.newScenario.optionName = "Send to clearance"
		set context.newScenario.description = "Take the lot out of the shippable stock now (status Clearance)."
		set context.newScenario.costImpact = risk.riskValue
		set context.newScenario.timeImpact = 0
		set context.newScenario.feasibility = 5
		set context.newScenario.recommended = 0
		do context.addScenarioToAnalysis()
	} else {
		set context.analysis.rootCauseAnalysis = "The risk behind this issue no longer exists."
	}
	set sc = context.saveWorkflowAnalysisToIssue()
	$$$LOGINFO("LotAtRiskAnalysis lot "_context.lotId_" saveWorkflowAnalysisToIssue: "_$system.Status.GetErrorText(sc))
]]>
</code>
<call name='askSam' target='MondayBrief Sam' async='1' xpos='200' ypos='550' >
<request type='EnsLib.Workflow.TaskRequest' >
<assign property='callrequest.%Actions' value='"1,2"' action='set' />
<assign property='callrequest.%Subject' value='"Lot leaving the 21-day window today: pick it or clear it"' action='set' />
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
	// The issue may have closed by itself while waiting (the lot was reserved by another decision, or its time passed).
	if '##class(MondayBrief.Risk.Engine).IsActionable(context.riskUid, request.issueId, .why) {
		$$$LOGINFO("Lot "_context.lotId_", option "_context.selectedOption_" not applied: "_why)
		set issue = ##class(MondayBrief.Reservations).OpenByUid("SC.Data.Issue", request.issueId)
		if $isobject(issue) && (issue.status '= "closed") { do ##class(SC.Core.Util.IssueUtil).WorkflowActionStatus(request.issueId, $$$OK) }
	} else {
		if context.selectedOption = "1" {
			set context.actionStatus = ##class(MondayBrief.Reservations).ReserveForLot(context.lotId, request.issueId, 0, .result)
			$$$LOGINFO("Pick today, lot "_context.lotId_": "_$select(context.actionStatus:result.%ToJSON(), 1:$system.Status.GetErrorText(context.actionStatus)))
		} elseif context.selectedOption = "2" {
			set context.actionStatus = ##class(MondayBrief.Reservations).Clearance(context.lotId)
			$$$LOGINFO("Clearance, lot "_context.lotId_": "_$system.Status.GetErrorText(context.actionStatus))
		} else {
			set context.actionStatus = $$$ERROR($$$GeneralError, "Unknown option "_context.selectedOption)
		}
		set sc = ##class(SC.Core.Util.IssueUtil).WorkflowActionStatus(request.issueId, context.actionStatus)
		$$$LOGINFO("WorkflowActionStatus: "_$system.Status.GetErrorText(sc))
		set sc = ##class(MondayBrief.Risk.Engine).Refresh(1)
		$$$LOGINFO("Refresh after lot decision: "_$system.Status.GetErrorText(sc))
	}
]]>
</code>
</sequence>
</process>
}

}
