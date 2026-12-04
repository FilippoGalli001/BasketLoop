/// Issue analysis for a storage zone that goes above 60% RH in the next 72 hours with sensitive stock in it (KPI
/// HumidityRiskNext72h). Says when and how humid, what is there, and waits for Sam in the Workflow inbox:
/// 1 = move the sensitive stock to the driest zone of the next 72 hours; 2 = keep it there and watch.
/// Before acting it checks that the risk is still open: the issue may have closed by itself in the meantime.
Class MondayBrief.BP.HumidityAnalysis Extends Ens.BusinessProcessBPL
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
<property name='zoneId' type='%String' instantiate='0' />
<property name='riskUid' type='%String' instantiate='0' >
<parameters>
<parameter name='MAXLEN'  value='120' />
</parameters>
</property>
<property name='targetZone' type='%String' instantiate='0' />
<property name='hasRisk' type='%Boolean' instantiate='0' />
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
	set context.hasRisk = 0, now = ##class(MondayBrief.Clock).Now()
	if $isobject(risk) {
		set context.zoneId = risk.subjectId, context.riskUid = risk.uid
		set sc = ##class(MondayBrief.Humidity).Outlook(context.zoneId, now, .firstWarn, .first, .max, .warnHours, .watchHours)
		set context.hasRisk = $isobject(first)
	}
	if context.hasRisk {
		set zone = ##class(MondayBrief.Reservations).OpenByUid("SC.Data.StorageZone", context.zoneId)
		set zoneName = $select($isobject(zone):zone.name, 1:context.zoneId)
		set sc = ##class(MondayBrief.Humidity).SensitiveStock(context.zoneId, .units, .value, .detail)
		set context.targetZone = ##class(MondayBrief.Humidity).DriestZone(context.zoneId, now, .targetMax)
		set target = ##class(MondayBrief.Reservations).OpenByUid("SC.Data.StorageZone", context.targetZone)
		set targetName = $select($isobject(target):target.name, 1:context.targetZone)
		set what = "", p = ""
		for { set p = $order(detail(p), 1, u) quit:p=""  set what = what_$select(what="":"", 1:", ")_u_" "_##class(MondayBrief.Cube.Util).ProductName(p) }
		set rca = zoneName_" will reach "_first.humidity_"% RH at "_$piece(first.time, " ", 2)_" on "_$piece(first.time, " ", 1)_" ("_first.temperature_" C in the zone"
		set:first.outdoorHumidity'="" rca = rca_"; outside "_first.outdoorTemperature_" C at "_first.outdoorHumidity_"%"
		set rca = rca_"). In the next 72 hours it is above 60% for "_warnHours_" h and above 50% for "_watchHours_" h, max "_max_"%. The GCCA storage manual says candy should at no time be stored above 60% RH."
		set context.analysis.severity = 1
		set context.analysis.urgency = 2
		set context.analysis.rootCauseAnalysis = rca
		set context.analysis.impactAnalysis = "Sensitive shippable stock in the zone: "_what_" ("_units_" units, $"_$fnumber(value, ",", 2)_")."
		do context.createNewScenario()
		set context.newScenario.optionNumber = "1"
		set context.newScenario.optionName = "Move to "_targetName
		set context.newScenario.description = "Move the sensitive stock to "_targetName_", the driest zone of the next 72 hours (max "_targetMax_"% RH)."
		set context.newScenario.costImpact = 0
		set context.newScenario.timeImpact = 0
		set context.newScenario.feasibility = 4
		set context.newScenario.recommended = 1
		do context.addScenarioToAnalysis()
		do context.createNewScenario()
		set context.newScenario.optionNumber = "2"
		set context.newScenario.optionName = "Keep and watch"
		set context.newScenario.description = "Leave the stock where it is and check the zone before "_$piece(first.time, " ", 2)_" on "_$piece(first.time, " ", 1)_"."
		set context.newScenario.costImpact = 0
		set context.newScenario.timeImpact = 0
		set context.newScenario.feasibility = 5
		set context.newScenario.recommended = 0
		do context.addScenarioToAnalysis()
	} else {
		set context.analysis.rootCauseAnalysis = "The risk behind this issue no longer exists."
	}
	set sc = context.saveWorkflowAnalysisToIssue()
	$$$LOGINFO("HumidityAnalysis zone "_context.zoneId_" saveWorkflowAnalysisToIssue: "_$system.Status.GetErrorText(sc))
]]>
</code>
<if name='riskFound' condition='context.hasRisk' xpos='200' ypos='550' xend='200' yend='900' >
<true>
<call name='askSam' target='MondayBrief Sam' async='1' xpos='335' ypos='650' >
<request type='EnsLib.Workflow.TaskRequest' >
<assign property='callrequest.%Actions' value='"1,2"' action='set' />
<assign property='callrequest.%Subject' value='"Humid zone ahead: move the sensitive stock or keep it"' action='set' />
<assign property='callrequest.%Message' value='context.analysis.rootCauseAnalysis' action='set' />
</request>
<response type='EnsLib.Workflow.TaskResponse' >
<assign property='context.selectedOption' value='callresponse.%Action' action='set' />
</response>
</call>
<sync name='waitSam' calls='askSam' type='all' xpos='335' ypos='750' />
<code name='act' xpos='335' ypos='850' >
<![CDATA[
	// context.issueId is empty after the Workflow wait (the context is reloaded); request.issueId survives.
	if '##class(MondayBrief.Risk.Engine).IsActionable(context.riskUid, request.issueId, .why) {
		$$$LOGINFO("Humidity, zone "_context.zoneId_", option "_context.selectedOption_" not applied: "_why)
		set issue = ##class(MondayBrief.Reservations).OpenByUid("SC.Data.Issue", request.issueId)
		if $isobject(issue) && (issue.status '= "closed") { do ##class(SC.Core.Util.IssueUtil).WorkflowActionStatus(request.issueId, $$$OK) }
	} else {
		if context.selectedOption = "1" {
			set context.actionStatus = ##class(MondayBrief.Humidity).MoveSensitive(context.zoneId, context.targetZone, .result)
			$$$LOGINFO("Move sensitive stock: "_$select(context.actionStatus:result.%ToJSON(), 1:$system.Status.GetErrorText(context.actionStatus)))
		} elseif context.selectedOption = "2" {
			set context.actionStatus = ##class(MondayBrief.Humidity).Accept(context.zoneId)
			$$$LOGINFO("Keep and watch, zone "_context.zoneId_": "_$system.Status.GetErrorText(context.actionStatus))
		} else {
			set context.actionStatus = $$$ERROR($$$GeneralError, "Unknown option "_context.selectedOption)
		}
		set sc = ##class(SC.Core.Util.IssueUtil).WorkflowActionStatus(request.issueId, context.actionStatus)
		$$$LOGINFO("WorkflowActionStatus: "_$system.Status.GetErrorText(sc))
		set sc = ##class(MondayBrief.Risk.Engine).Refresh(1)
		$$$LOGINFO("Refresh after humidity decision: "_$system.Status.GetErrorText(sc))
	}
]]>
</code>
</true>
</if>
</sequence>
</process>
}

}
