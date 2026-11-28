/// Reset demo: brings the data back to the state right after the install, so a judge (or a test) starts again from
/// Monday 07:30 with the four issues. It undoes what Sam's decisions write, in this order:
/// 1. risks deleted first, so an analysis waiting for Sam finds no open risk and ends without acting;
/// 2. Workflow tasks still open are completed as cancelled (the waiting analyses resume and end);
/// 3. issues and their analyses deleted; reservations deleted;
/// 4. lots: received lots deleted, reserved quantity and clearance cleared, zones placed again from the dataset;
///    order lines back to Active; trucks confirmed in the Brief back to Shipped;
/// 5. business clock and weather mode (replay) back to the defaults, recorded week imported again, mock portal emptied;
/// 6. refresh: risks, cubes, KPI issues, analyses. The issues reach Sam again in about a minute.
Class MondayBrief.Demo
{

/// Marker written by MondayBrief.Inbound.ConfirmArrival in SupplyShipment.notes.
Parameter CONFIRMED = "Confirmed at the dock in the Monday Brief";

ClassMethod Reset(Output pResult As %DynamicObject) As %Status
{
	set pResult = {}, sc = $$$OK
	try {
		$$$ThrowOnError(##class(MondayBrief.Clock).Set(##class(MondayBrief.Clock).#DEFAULT))
		set pResult.risks = ..Exec("DELETE FROM SC_Data.RiskItem")
		set pResult.tasks = ..CancelTasks()
		hang:pResult.tasks 2
		set pResult.issues = ..Exec("DELETE FROM SC_Data.Issue")
		do ..Exec("DELETE FROM SC_Core_Data_Internal.IssueAnalysis")
		set pResult.reservations = ..Exec("DELETE FROM SC_Data.Reservation")
		set pResult.receivedLots = ..Exec("DELETE FROM SC_Data.ProductInventory WHERE uid %STARTSWITH 'IN-'")
		do ..Exec("UPDATE SC_Data.ProductInventory SET quantityReserved = NULL, status = NULL WHERE quantityReserved IS NOT NULL OR status IS NOT NULL")
		set pResult.lines = ..Exec("UPDATE SC_Data.SalesOrderLine SET status = 'Active' WHERE status = 'Reserved'")
		set pResult.trucks = ..Exec("UPDATE SC_Data.SupplyShipment SET status = 'Shipped', actualTimeOfArrival = NULL, deliveredDateTime = NULL, notes = NULL WHERE notes %STARTSWITH '"_..#CONFIRMED_"'")
		set dir = ##class(%File).ParentDirectoryName(##class(%File).GetDirectory(##class(MondayBrief.Setup.Install).ReplayPath()))
		$$$ThrowOnError(##class(MondayBrief.Humidity).LoadZones(##class(%File).NormalizeDirectory(dir_"mondaybrief"), 0))
		do ..Exec("DELETE FROM SC_Data.HumidityReading WHERE uid %STARTSWITH 'WX-'")
		$$$ThrowOnError(##class(MondayBrief.Setup.Install).WeatherReplay(##class(MondayBrief.Setup.Install).ReplayPath(), 0))
		kill ^MondayBrief.MockPortal
		$$$ThrowOnError(##class(MondayBrief.Risk.Engine).Refresh(1))
		$$$ThrowOnError(##class(SC.Core.Tasks.AnalyzeAllNewIssues).%New().OnTask())
		// Last: switching the mode restarts the weather service, which imports the same week again (an update, so it
		// cannot collide with the import above).
		if ##class(MondayBrief.Brief).WeatherMode() '= "replay" { $$$ThrowOnError(##class(MondayBrief.Brief).SetWeatherMode("replay")) }
		set pResult.openRisks = ..Count("SC_Data.RiskItem WHERE status = 'Open'")
		set pResult.newIssues = ..Count("SC_Data.Issue")
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// Complete every open Workflow task of an issue analysis as cancelled; returns how many.
ClassMethod CancelTasks() As %Integer [ Private ]
{
	set n = 0
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT workflowId FROM SC_Core_Data_Internal.IssueAnalysis WHERE workflowId IS NOT NULL")
	while rs.%Next() {
		set task = ##class(EnsLib.Workflow.TaskResponse).%OpenId(rs.workflowId)
		continue:'$isobject(task)
		continue:task.%TaskStatus.IsComplete
		set:##class(EnsLib.Workflow.Engine).CompleteTask(task, "") n = n + 1
	}
	quit n
}

ClassMethod Exec(pSql As %String) As %Integer [ Private ]
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, pSql)
	if rs.%SQLCODE < 0 { $$$ThrowStatus($$$ERROR($$$SQLCode, rs.%SQLCODE, rs.%Message)) }
	quit +rs.%ROWCOUNT
}

ClassMethod Count(pFrom As %String) As %Integer [ Private ]
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM "_pFrom)
	do rs.%Next()
	quit rs.n
}

}
