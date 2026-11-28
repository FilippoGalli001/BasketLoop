/// Issue analysis for a component short today with trucks past their ETA (KPI DockCheckInToday). Names the nearest
/// truck, waits for Sam in the Workflow inbox, then acts:
/// 1 = the truck is at the dock: confirm it (new lots, shipment Delivered), which may end the shortage;
/// 2 = it is not: remind its supplier through the supplier portal (REST, in the Visual Trace of this session).
/// Before acting it checks that the risk is still open: the issue may have closed by itself in the meantime.
Class MondayBrief.BP.DockCheckInAnalysis Extends Ens.BusinessProcessBPL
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
<property name='riskUid' type='%String' instantiate='0' >
<parameters>
<parameter name='MAXLEN'  value='100' />
</parameters>
</property>
<property name='shipmentId' type='%String' instantiate='0' >
<parameters>
<parameter name='MAXLEN'  value='100' />
</parameters>
</property>
<property name='componentId' type='%String' instantiate='0' />
<property name='hasRisk' type='%Boolean' instantiate='0' />
<property name='actionable' type='%Boolean' instantiate='0' />
<property name='reminder' type='MondayBrief.Msg.SupplierReminder' instantiate='0' />
<property name='ticket' type='%String' instantiate='0' >
<parameters>
<parameter name='MAXLEN'  value='100' />
</parameters>
</property>
<property name='actionStatus' type='%Status' instantiate='0' />
</context>
<sequence xend='200' yend='1400' >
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
	set truck = ""
	if $isobject(risk) {
		set context.riskUid = risk.uid, context.shipmentId = risk.subjectId, context.componentId = risk.productId
		set truck = ##class(MondayBrief.Inbound).Truck(context.shipmentId, context.componentId)
	}
	set context.hasRisk = (truck '= "")
	if context.hasRisk {
		set name = ##class(MondayBrief.Cube.Util).ProductName(context.componentId), supplier = ##class(MondayBrief.Cube.Util).SupplierName($list(truck, 1))
		set sc = ##class(MondayBrief.Inbound).OverdueTrucks(context.componentId, .trucks, .units)
		set n = $order(trucks(""), -1)
		set context.analysis.severity = 1
		set context.analysis.urgency = 1
		set context.analysis.rootCauseAnalysis = "Store orders due today are "_(+risk.quantity)_" "_name_" short of the free shippable stock. "_n_" trucks carrying "_(+units)_" "_name_" are past their ETA and not confirmed at the dock. The nearest is truck "_##class(MondayBrief.Cube.Util).ShortId(context.shipmentId)_" from "_supplier_", ETA "_$list(truck, 2)_", expected by "_$list(truck, 3)_" with the supplier's typical delay."
		set context.analysis.impactAnalysis = "If it is at the dock, confirming it adds "_##class(MondayBrief.Inbound).Contents(context.shipmentId)_" to the stock now, and the shortage is decided again on the new stock. If it is not, a reminder asks "_supplier_" for a delivery time."
		do context.createNewScenario()
		set context.newScenario.optionNumber = "1"
		set context.newScenario.optionName = "Confirm at the dock"
		set context.newScenario.description = "The truck is here: receive it (one lot per line, shipment Delivered at the business clock)."
		set context.newScenario.costImpact = 0
		set context.newScenario.timeImpact = 0
		set context.newScenario.feasibility = 5
		set context.newScenario.recommended = 1
		do context.addScenarioToAnalysis()
		do context.createNewScenario()
		set context.newScenario.optionNumber = "2"
		set context.newScenario.optionName = "Remind "_supplier
		set context.newScenario.description = "The truck is not here: send a reminder to the supplier portal (mock in this demo) and wait until the next business day."
		set context.newScenario.costImpact = 0
		set context.newScenario.timeImpact = 0
		set context.newScenario.feasibility = 5
		set context.newScenario.recommended = 0
		do context.addScenarioToAnalysis()
	} else {
		set context.analysis.rootCauseAnalysis = "The risk behind this issue no longer exists."
	}
	set sc = context.saveWorkflowAnalysisToIssue()
	$$$LOGINFO("DockCheckInAnalysis truck "_context.shipmentId_" saveWorkflowAnalysisToIssue: "_$system.Status.GetErrorText(sc))
]]>
</code>
<if name='riskFound' condition='context.hasRisk' xpos='200' ypos='550' xend='200' yend='1300' >
<true>
<call name='askSam' target='MondayBrief Sam' async='1' xpos='335' ypos='700' >
<request type='EnsLib.Workflow.TaskRequest' >
<assign property='callrequest.%Actions' value='"1,2"' action='set' />
<assign property='callrequest.%Subject' value='"Overdue truck: is it at the dock?"' action='set' />
<assign property='callrequest.%Message' value='context.analysis.rootCauseAnalysis' action='set' />
</request>
<response type='EnsLib.Workflow.TaskResponse' >
<assign property='context.selectedOption' value='callresponse.%Action' action='set' />
</response>
</call>
<sync name='waitSam' calls='askSam' type='all' xpos='335' ypos='800' />
<code name='check' xpos='335' ypos='900' >
<![CDATA[
	// context.issueId is empty after the Workflow wait (the context is reloaded); request.issueId survives.
	set context.actionable = ##class(MondayBrief.Risk.Engine).IsActionable(context.riskUid, request.issueId, .why)
	$$$LOGINFO("Dock check-in, option "_context.selectedOption_": "_$select(context.actionable:"actionable", 1:"not applied, "_why))
	if context.actionable && (context.selectedOption = "2") {
		set context.reminder = ##class(MondayBrief.Inbound).ReminderFor(context.componentId, request.issueId)
	}
]]>
</code>
<if name='remind' condition='$isobject(context.reminder)' xpos='335' ypos='1000' xend='335' yend='1150' >
<true>
<call name='remindSupplier' target='MondayBrief Supplier Portal' async='0' xpos='470' ypos='1075' >
<request type='MondayBrief.Msg.SupplierReminder' >
<assign property='callrequest' value='context.reminder' action='set' />
</request>
<response type='MondayBrief.Msg.SupplierReminderAck' >
<assign property='context.ticket' value='callresponse.ticket' action='set' />
</response>
</call>
</true>
</if>
<code name='act' xpos='335' ypos='1225' >
<![CDATA[
	if 'context.actionable {
		// The issue closed by itself, or the risk changed: close the issue if it is still open, act on nothing.
		set issue = ##class(MondayBrief.Reservations).OpenByUid("SC.Data.Issue", request.issueId)
		if $isobject(issue) && (issue.status '= "closed") { do ##class(SC.Core.Util.IssueUtil).WorkflowActionStatus(request.issueId, $$$OK) }
	} else {
		if context.selectedOption = "1" {
			set context.actionStatus = ##class(MondayBrief.Inbound).ConfirmArrival(context.shipmentId, request.issueId, .result)
			$$$LOGINFO("Confirm at the dock, truck "_context.shipmentId_": "_$select(context.actionStatus:result.%ToJSON(), 1:$system.Status.GetErrorText(context.actionStatus)))
		} elseif context.selectedOption = "2" {
			if context.ticket '= "" {
				set context.actionStatus = ##class(MondayBrief.Inbound).MarkReminded(context.componentId)
			} else {
				set context.actionStatus = $$$ERROR($$$GeneralError, "The supplier portal gave no ticket")
			}
			$$$LOGINFO("Reminder, truck "_context.shipmentId_": ticket "_context.ticket_", "_$system.Status.GetErrorText(context.actionStatus))
		} else {
			set context.actionStatus = $$$ERROR($$$GeneralError, "Unknown option "_context.selectedOption)
		}
		set sc = ##class(SC.Core.Util.IssueUtil).WorkflowActionStatus(request.issueId, context.actionStatus)
		$$$LOGINFO("WorkflowActionStatus: "_$system.Status.GetErrorText(sc))
		set sc = ##class(MondayBrief.Risk.Engine).Refresh(1)
		$$$LOGINFO("Refresh after dock decision: "_$system.Status.GetErrorText(sc))
	}
]]>
</code>
</true>
</if>
</sequence>
</process>
}

}
