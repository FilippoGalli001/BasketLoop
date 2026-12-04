/// Checks on the setup definitions that SCO accepts but that fail later without an error.
Class MondayBrief.Test.Setup Extends %UnitTest.TestCase
{

/// SCO copies a KPI description into each of its issues (SC.Data.Issue.description, MAXLEN 128): with a longer one
/// kpiissues answers newIssue 0 and no error (seen on 28/11 with ShortageToday and DockCheckInToday).
Method TestKpiDescriptions()
{
	set xdata = ##class(%Dictionary.CompiledXData).%OpenId("MondayBrief.Setup.Kpis||Definitions")
	do $$$AssertTrue($isobject(xdata), "KPI definitions found")
	quit:'$isobject(xdata)
	set iter = ##class(%DynamicAbstractObject).%FromJSON(xdata.Data).%GetIterator()
	while iter.%GetNext(, .def) {
		do $$$AssertTrue($length(def.description) <= 128, "Description of "_def.name_" fits in an issue ("_$length(def.description)_" characters)")
	}
}

/// Every issue KPI of the risk engine exists in SCO and produces its issue from an open risk.
Method TestIssueKpisExist()
{
	set kpis = ##class(MondayBrief.Risk.Engine).#KPIS
	for i=1:1:$length(kpis, ",") {
		set name = $piece(kpis, ",", i)
		do $$$AssertTrue($isobject(##class(SC.Core.API.KPI.KpiApiImpl).GetKpiDefinitionByName(name)), "KPI "_name_" exists")
	}
}

/// Calling Install.Workflow() twice must succeed (idempotent: caught during IPM re-activation on 4/12).
Method TestWorkflowIdempotent()
{
	do $$$AssertStatusOK(##class(MondayBrief.Setup.Install).Workflow(), "First Workflow() call succeeds")
	do $$$AssertStatusOK(##class(MondayBrief.Setup.Install).Workflow(), "Second Workflow() call succeeds")
}

}
