/// Production service of the Monday Brief risk engine.
/// - First call after the Production starts: full refresh (risks, our cubes, KPI issues) and analysis of the new
///   issues, so a fresh container shows Sam's issues within seconds instead of waiting for SCO's master task.
/// - Every call: start the Scenario Analysis of the shortage issues that have no analysis yet (SCO's master task
///   creates KPI issues too, but a KPI cannot name a scenario template, see MondayBrief.Risk.Engine), and close the
///   Workflow tasks of issues that closed as noLongerValid.
/// - Every call: if an Open risk has its issue closed as noLongerValid (a KPI update read the risk cube while a refresh
///   rebuilt it, see MondayBrief.Risk.Engine), refresh: the risk gets a new episode and its issue comes back.
Class MondayBrief.Risk.Service Extends Ens.BusinessService
{

Parameter ADAPTER = "Ens.InboundAdapter";

/// Present only while the Docker build runs the install (see Dockerfile).
Parameter BUILDMARKER = "/tmp/mondaybrief.building";

Property Started As %Boolean [ InitialExpression = 0 ];

ClassMethod Count(pFrom As %String) As %Integer [ Private ]
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM "_pFrom)
	quit:rs.%SQLCODE<0 0
	do rs.%Next()
	quit +rs.n
}

Method OnProcessInput(pInput As %RegisteredObject, Output pOutput As %RegisteredObject) As %Status
{
	// Idle during the Docker build (the Dockerfile creates this file for the install step only): no issue may be
	// created in the image. An environment variable does not work: IRIS does not pass it to its jobs (28/11).
	quit:##class(%File).Exists(..#BUILDMARKER) $$$OK
	// Idle while the unit tests run on the live data: a refresh would read their uncommitted rows (6/12).
	quit:##class(MondayBrief.Risk.Engine).TestsRunning() $$$OK
	if '..Started {
		set ..Started = 1
		set sc = ##class(MondayBrief.Risk.Engine).Refresh(1)
		$$$LOGINFO("Risk engine refresh at start: "_$system.Status.GetErrorText(sc))
		set sc = ##class(SC.Core.Tasks.AnalyzeAllNewIssues).%New().OnTask()
		$$$LOGINFO("Analysis of new issues at start: "_$system.Status.GetErrorText(sc))
	}
	if ##class(MondayBrief.Risk.Engine).WronglyClosed(.uids) {
		set sc = ##class(MondayBrief.Risk.Engine).Refresh(1), list = "", uid = ""
		for { set uid = $order(uids(uid)) quit:uid=""  set list = list_$select(list="":"", 1:", ")_uid }
		$$$LOGWARNING("Open risks with their issue closed as noLongerValid ("_list_"): refresh for a new episode: "_$system.Status.GetErrorText(sc))
	}
	set sc = ##class(MondayBrief.Risk.Engine).StartShortageAnalyses()
	if 'sc { $$$LOGERROR("Shortage analyses: "_$system.Status.GetErrorText(sc)) }
	// SCO's master task starts the analyses of new issues and updates their status once a minute, so an issue could
	// wait up to two minutes before Sam sees it (seen on 28/11: 43 to 113 s). Between its runs this service calls the
	// same two SCO tasks when there is something to do, but not around the minute, when the master task runs them
	// itself (the same issue could get two analyses).
	set second = $piece($ztime($piece($horolog, ",", 2)), ":", 3)
	if (second >= 15) && (second <= 50) {
		if ..Count("SC_Data.Issue i WHERE i.status = 'open' AND i.processName IS NOT NULL AND NOT EXISTS (SELECT 1 FROM SC_Core_Data_Internal.IssueAnalysis a WHERE a.issueId = i.ID)") {
			set sc = ##class(SC.Core.Tasks.AnalyzeAllNewIssues).%New().OnTask()
			if 'sc { $$$LOGERROR("Analysis of new issues: "_$system.Status.GetErrorText(sc)) }
		}
		if ..Count("SC_Core_Data_Internal.IssueAnalysis WHERE status IN ('created', 'running custom bp')") {
			set sc = ##class(SC.Core.Tasks.CheckIssueAnalysisStatus).%New().OnTask()
			if 'sc { $$$LOGERROR("Analysis status: "_$system.Status.GetErrorText(sc)) }
		}
	}
	// Issues closed by SCO's own KPI update leave their Workflow task open too.
	set sc = ##class(MondayBrief.Risk.Engine).CloseOrphanTasks(.closed)
	if 'sc { $$$LOGERROR("Orphan Workflow tasks: "_$system.Status.GetErrorText(sc)) }
	if closed { $$$LOGINFO("Workflow tasks of issues no longer valid closed: "_closed) }
	quit $$$OK
}

}
