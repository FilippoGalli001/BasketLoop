/// Call action run when Sam resolves a scarce-component scenario analysis (chooses an option on the issue).
/// It records the chosen allocation policy on the scenario analysis. Reserving the lots for the chosen lines is the
/// next step.
Class MondayBrief.SAM.CallAction Extends Ens.BusinessProcess
{

Method OnRequest(request As SC.Core.BP.Message.CallActionRequest, Output response As Ens.Response) As %Status
{
	set status = $$$OK
	try {
		$$$LOGINFO("MondayBrief call action: rule="_request.transformationRuleName_" run="_request.scenarioAnalysisId)
		set status = ##class(SC.Core.Analytics.SAM.API.ScenarioAnalysisApiImpl).CallActionStatus(request.scenarioAnalysisId, $$$OK, "Allocation "_request.transformationRuleName_" chosen by Sam")
	} catch ex {
		set status = ex.AsStatus()
	}
	quit status
}

}
