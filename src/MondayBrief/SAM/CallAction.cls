/// Call action run when Sam resolves a scarce-component scenario analysis (chooses an option on the issue).
/// It applies the chosen rule on the live data: the same plan, computed on the real tables, is reserved line by line
/// (MondayBrief.Reservations), then the risks are refreshed. Horizon: the backlog due by the business date.
/// Option C (OldestFirstRemind) also reminds the supplier of the nearest overdue truck of each scarce component,
/// through the supplier portal operation, so the reminder shows in the Visual Trace of this session.
Class MondayBrief.SAM.CallAction Extends Ens.BusinessProcess
{

/// Production host that sends reminders to the supplier portal.
Parameter PORTAL = "MondayBrief Supplier Portal";

Method OnRequest(request As SC.Core.BP.Message.CallActionRequest, Output response As Ens.Response) As %Status
{
	set status = $$$OK
	try {
		set today = $piece(##class(MondayBrief.Clock).Now(), " ", 1)
		set status = ##class(MondayBrief.SAM.Allocation).Apply(request.transformationRuleName, today, request.scenarioAnalysisId, .result)
		set message = $select(status:"Allocation "_result.rule_" applied: "_result.lines_" lines reserved, "_result.failed_" not reservable", 1:$system.Status.GetErrorText(status))
		$$$LOGINFO("MondayBrief call action: "_message)
		if status && (request.transformationRuleName = "OldestFirstRemind") {
			set iter = result.scarce.%GetIterator()
			while iter.%GetNext(, .comp) {
				set reminder = ##class(MondayBrief.Inbound).ReminderFor(comp, request.scenarioAnalysisId)
				continue:'$isobject(reminder)
				set sc = ..SendRequestSync(..#PORTAL, reminder, .ack)
				if sc {
					set sc = ##class(MondayBrief.Inbound).MarkReminded(comp)
					set message = message_"; reminder "_ack.ticket_" sent to "_reminder.supplierId_" for "_reminder.shipmentId
				} else {
					set message = message_"; reminder for "_comp_" failed: "_$system.Status.GetErrorText(sc)
				}
				$$$LOGINFO("MondayBrief call action: "_message)
				set:'sc status = sc
			}
		}
		// Report to SCO first, so it closes the issue as Sam's decision; then refresh. The other way round, the refresh
		// closes the KPI issue as noLongerValid and SCO refuses the status: "Issue not in workflow action triggered
		// stage" (seen on 28/11).
		set sc = ##class(SC.Core.Analytics.SAM.API.ScenarioAnalysisApiImpl).CallActionStatus(request.scenarioAnalysisId, status, message)
		$$$LOGINFO("MondayBrief call action status: "_$system.Status.GetErrorText(sc))
		set refresh = ##class(MondayBrief.Risk.Engine).Refresh(1)
		$$$LOGINFO("MondayBrief refresh after allocation: "_$system.Status.GetErrorText(refresh))
		set:status status = sc
	} catch ex {
		set status = ex.AsStatus()
	}
	quit status
}

}
