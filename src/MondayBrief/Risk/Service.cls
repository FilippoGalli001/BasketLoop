/// Production service of the Monday Brief risk engine.
/// - First call after the Production starts: full refresh (risks, our cubes, KPI issues) and analysis of the new
///   issues, so a fresh container shows Sam's issues within seconds instead of waiting for SCO's master task.
/// - Every call: start the Scenario Analysis of the shortage issues that have no analysis yet (SCO's master task
///   creates KPI issues too, but a KPI cannot name a scenario template, see MondayBrief.Risk.Engine), and close the
///   Workflow tasks of issues that closed as noLongerValid.
Class MondayBrief.Risk.Service Extends Ens.BusinessService
{

Parameter ADAPTER = "Ens.InboundAdapter";

/// Present only while the Docker build runs the install (see Dockerfile).
Parameter BUILDMARKER = "/tmp/mondaybrief.building";

Property Started As %Boolean [ InitialExpression = 0 ];

Method OnProcessInput(pInput As %RegisteredObject, Output pOutput As %RegisteredObject) As %Status
{
	// Idle during the Docker build (the Dockerfile creates this file for the install step only): no issue may be
	// created in the image. An environment variable does not work: IRIS does not pass it to its jobs (28/11).
	quit:##class(%File).Exists(..#BUILDMARKER) $$$OK
	if '..Started {
		set ..Started = 1
		set sc = ##class(MondayBrief.Risk.Engine).Refresh(1)
		$$$LOGINFO("Risk engine refresh at start: "_$system.Status.GetErrorText(sc))
		set sc = ##class(SC.Core.Tasks.AnalyzeAllNewIssues).%New().OnTask()
		$$$LOGINFO("Analysis of new issues at start: "_$system.Status.GetErrorText(sc))
	}
	set sc = ##class(MondayBrief.Risk.Engine).StartShortageAnalyses()
	if 'sc { $$$LOGERROR("Shortage analyses: "_$system.Status.GetErrorText(sc)) }
	// Issues closed by SCO's own KPI update leave their Workflow task open too.
	set sc = ##class(MondayBrief.Risk.Engine).CloseOrphanTasks(.closed)
	if 'sc { $$$LOGERROR("Orphan Workflow tasks: "_$system.Status.GetErrorText(sc)) }
	if closed { $$$LOGINFO("Workflow tasks of issues no longer valid closed: "_closed) }
	quit $$$OK
}

}
