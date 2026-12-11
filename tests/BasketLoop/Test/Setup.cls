/// Checks on the setup definitions that SCO accepts but that fail later without an error.
Class BasketLoop.Test.Setup Extends BasketLoop.Test.Case
{

/// SCO copies a KPI description into each of its issues (SC.Data.Issue.description, MAXLEN 128): with a longer one
/// kpiissues answers newIssue 0 and no error (seen on 28/11 with ShortageToday and DockCheckInToday).
Method TestKpiDescriptions()
{
	set xdata = ##class(%Dictionary.CompiledXData).%OpenId("BasketLoop.Setup.Kpis||Definitions")
	do $$$AssertTrue($isobject(xdata), "KPI definitions found")
	quit:'$isobject(xdata)
	set iter = ##class(%DynamicAbstractObject).%FromJSON(xdata.Data).%GetIterator()
	while iter.%GetNext(, .def) {
		do $$$AssertTrue($length(def.description) <= 128, "Description of "_def.name_" fits in an issue ("_$length(def.description)_" characters)")
	}
}

/// The page shows the Management Portal links (Workflow inbox, Messages and Visual Trace) only to users with Use on
/// %Ens_Portal in their own roles: SuperUser yes, the read-only BI user bi (created by the install) no. The demo user
/// sam is checked the same way by tests/e2e/sam.sh, through GET /brief.
Method TestPortalLinks()
{
	do $$$AssertEquals(##class(BasketLoop.Brief).PortalAllowed("SuperUser"), 1, "SuperUser gets the portal links")
	do $$$AssertEquals(##class(BasketLoop.Brief).PortalAllowed("bi"), 0, "bi does not")
	do $$$AssertEquals(##class(BasketLoop.Brief).PortalAllowed("NoSuchUser"), 0, "an unknown user does not")
}

/// Every issue KPI of the risk engine exists in SCO (the issues they raise: e2e start.sh, reset.sh, flows.sh).
Method TestIssueKpisExist()
{
	set kpis = ##class(BasketLoop.Risk.Engine).#KPIS
	for i=1:1:$length(kpis, ",") {
		set name = $piece(kpis, ",", i)
		do $$$AssertTrue($isobject(##class(SC.Core.API.KPI.KpiApiImpl).GetKpiDefinitionByName(name)), "KPI "_name_" exists")
	}
}

/// While a test class runs, another process (a service of the Production) sees the tests running and skips its refresh
/// (seen on 6/12: a refresh during a test turned the test's rows into a real new episode).
Method TestServicesSeeTestsRunning()
{
	kill ^IRIS.Temp.BasketLoop("testsRunning")
	job ##class(BasketLoop.Test.Setup).ProbeTestsRunning()
	for i=1:1:50 { quit:$data(^IRIS.Temp.BasketLoop("testsRunning"))  hang 0.1 }
	do $$$AssertEquals($get(^IRIS.Temp.BasketLoop("testsRunning")), 1, "Another process sees the tests running")
	kill ^IRIS.Temp.BasketLoop("testsRunning")
}

/// Run as a separate process by TestServicesSeeTestsRunning (^IRIS.Temp is not journaled: no transaction to undo it).
ClassMethod ProbeTestsRunning()
{
	set ^IRIS.Temp.BasketLoop("testsRunning") = ##class(BasketLoop.Risk.Engine).TestsRunning()
}

/// Calling Install.Workflow() twice must succeed (idempotent: caught during IPM re-activation on 4/12).
Method TestWorkflowIdempotent()
{
	do $$$AssertStatusOK(##class(BasketLoop.Setup.Install).Workflow(), "First Workflow() call succeeds")
	do $$$AssertStatusOK(##class(BasketLoop.Setup.Install).Workflow(), "Second Workflow() call succeeds")
}

}
