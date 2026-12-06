/// External BI: the SQL views MondayBrief_BI.* behind the Metabase dashboard "Inbound: who to call", and the read-only
/// user that reads them. Expected numbers: scripts/reference_bi.py (and scripts/reference_dock.py for the shortage of
/// today). Every test runs in a transaction that is rolled back, so the data stays as installed.
Class MondayBrief.Test.BI Extends MondayBrief.Test.Case
{

/// Nearest overdue truck with candy canes (PART001), Cocoa Ridge (SUP-0003), ETA Tue 8 Dec 09:00.
Parameter TRUCK = "d9882c88-e199-4d8b-a7c6-42243814230c";

Method OnBeforeOneTest(testname As %String) As %Status
{
	tstart
	quit ##class(MondayBrief.Clock).Set(##class(MondayBrief.Clock).#DEFAULT)
}

Method OnAfterOneTest(testname As %String) As %Status
{
	trollback
	quit ##class(MondayBrief.Clock).Set(##class(MondayBrief.Clock).#DEFAULT)
}

/// 110 trucks not arrived; 64 are late: 11 past their ETA and expected late, 37 past their ETA only, 16 expected late
/// only (48 past ETA and 27 expected late in all). One row per line: 118.
Method TestLateTrucks()
{
	set from = "MondayBrief_BI.LateInbound"
	do $$$AssertEquals(..Value("SELECT COUNT(DISTINCT shipmentId) FROM "_from), 64, "Late trucks")
	do $$$AssertEquals(..Value("SELECT COUNT(*) FROM "_from), 118, "Lines of late trucks")
	do $$$AssertEquals(..Trucks("lateness = 'Both'"), 11, "Past ETA and expected late")
	do $$$AssertEquals(..Trucks("lateness = 'Past ETA only'"), 37, "Past ETA only")
	do $$$AssertEquals(..Trucks("lateness = 'Expected late only'"), 16, "Expected late only")
	do $$$AssertEquals(..Trucks("daysPastEta IS NOT NULL"), 48, "Past ETA in all")
	do $$$AssertEquals(..Trucks("daysAfterRequested IS NOT NULL"), 27, "Expected late in all")
	for pair = $lb("Cocoa Ridge Chocolatiers", 11), $lb("Golden Oven Bakery", 12), $lb("Harvest Hollow Nut Co.", 15),
	           $lb("North Pole Confections", 9), $lb("Prairie Crunch Snacks", 10), $lb("Ribbon & Box Packaging", 7) {
		do $$$AssertEquals(..Trucks("supplier = '"_$replace($list(pair, 1), "'", "''")_"'"), $list(pair, 2), "Late trucks of "_$list(pair, 1))
	}
}

/// The truck to call first is late because its ETA (Tue 8 Dec) is 3 days before the snapshot (Fri 11 Dec 09:00); its
/// ETA is before the date CrunchCo requested (10 Dec), so it is not expected late. 3 lines.
Method TestTruckToCall()
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT lateness, daysPastEta, daysAfterRequested, truck FROM MondayBrief_BI.LateInbound WHERE shipmentId = ?", ..#TRUCK)
	set n = 0
	while rs.%Next() {
		set n = n + 1
		do $$$AssertEquals(rs.lateness, "Past ETA only", "Lateness")
		do $$$AssertEquals(+rs.daysPastEta, 3, "Days past ETA")
		do $$$AssertEquals(rs.daysAfterRequested, "", "Not expected late")
		do $$$AssertEquals(rs.truck, "d9882c88", "Truck id as in the data (lower case)")
	}
	do $$$AssertEquals(n, 3, "Lines of the truck")
}

/// Monday 07:30: candy canes are 63 short; 10 trucks not arrived carry 2,448 of them; the one to call first is
/// d9882c88, expected on Wed 16 Dec 07:30, waiting for Sam. Once Sam reminds the supplier, the view says so.
Method TestCallFirst()
{
	do $$$AssertStatusOK(##class(MondayBrief.Risk.Engine).ComputeRisks(##class(MondayBrief.Clock).Now()), "Risks computed")
	set from = "MondayBrief_BI.CallFirst"
	do $$$AssertEquals(..Value("SELECT COUNT(*) FROM "_from), 10, "Trucks carrying the short component")
	do $$$AssertEquals(..Value("SELECT SUM(unitsOnTruck) FROM "_from), 2448, "Candy canes on them")
	do $$$AssertEquals(..Value("SELECT COUNT(*) FROM "_from_" WHERE unitsShortToday = 63 AND component = 'PART001'"), 10, "Short today on every row")
	do $$$AssertEquals(..Value("SELECT COUNT(*) FROM "_from_" WHERE callFirst = 'Yes'"), 1, "One truck to call first")
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT shipmentId, truck, expectedArrival, samDecision, unitsOnTruck FROM "_from_" WHERE callFirst = 'Yes'")
	do rs.%Next()
	do $$$AssertEquals(rs.shipmentId, ..#TRUCK, "Truck to call first")
	do $$$AssertEquals(rs.truck, "d9882c88", "Truck id as in the data (lower case)")
	do $$$AssertEquals(rs.expectedArrival, "2026-12-16 07:30:00", "Expected arrival (engine)")
	do $$$AssertEquals(rs.samDecision, "Waiting for Sam", "Sam has not decided")
	do $$$AssertEquals(rs.unitsOnTruck, 440, "Candy canes on it")
	do $$$AssertEquals(..Value("SELECT COUNT(*) FROM "_from_" WHERE callFirst = 'No' AND samDecision IS NULL"), 9, "No decision text on the others")
	do $$$AssertStatusOK(##class(MondayBrief.Inbound).MarkReminded("PART001"), "Supplier reminded")
	do $$$AssertStatusOK(##class(MondayBrief.Risk.Engine).ComputeRisks(##class(MondayBrief.Clock).Now()), "Risks computed again")
	do $$$AssertEquals(..Value("SELECT samDecision FROM "_from_" WHERE callFirst = 'Yes'"), "Supplier reminded today", "Sam's decision shown")
}

/// Sam confirms the truck at the dock (delivered at the business clock, Monday 07:30): it leaves the late trucks, and
/// the snapshot stays Friday 11 Dec 09:00, so the other trucks keep their days past ETA and the supplier record is the
/// one of the dataset.
Method TestConfirmedTruckLeaves()
{
	do $$$AssertStatusOK(##class(MondayBrief.Inbound).ConfirmArrival(..#TRUCK, "TEST", .result), "Truck confirmed")
	do $$$AssertEquals(..Trucks("1 = 1"), 63, "Late trucks")
	do $$$AssertEquals(..Trucks("shipmentId = '"_..#TRUCK_"'"), 0, "Confirmed truck left")
	do $$$AssertEquals(..Trucks("lateness = 'Past ETA only'"), 36, "Past ETA only")
	do $$$AssertEquals(+..Value("SELECT MAX(daysPastEta) FROM MondayBrief_BI.LateInbound"), 7, "Oldest ETA still 7 days before the snapshot")
	do $$$AssertEquals(..Value("SELECT delivered FROM MondayBrief_BI.SupplierScorecard WHERE supplierId = 'SUP-0003'"), 276, "Record of Cocoa Ridge unchanged")
}

/// Delivered shipments per supplier, % late against the promised date, % late against the requested date.
Method TestSupplierRecord()
{
	set expected("SUP-0001") = $lb("North Pole Confections", "strategic", 304, 44.4, 5.6)
	set expected("SUP-0002") = $lb("Golden Oven Bakery", "strategic", 292, 43.5, 36.3)
	set expected("SUP-0003") = $lb("Cocoa Ridge Chocolatiers", "operational", 276, 33.0, 10.5)
	set expected("SUP-0004") = $lb("Harvest Hollow Nut Co.", "operational", 259, 38.2, 7.3)
	set expected("SUP-0005") = $lb("Prairie Crunch Snacks", "commodity", 267, 42.7, 40.4)
	set expected("SUP-0006") = $lb("Ribbon & Box Packaging", "commodity", 269, 39.8, 2.6)
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT * FROM MondayBrief_BI.SupplierScorecard")
	set n = 0
	while rs.%Next() {
		set n = n + 1, e = $get(expected(rs.supplierId))
		if e = "" { do $$$AssertFailure("Unexpected supplier "_rs.supplierId) continue }
		do $$$AssertEquals(rs.supplier, $list(e, 1), rs.supplierId_" name")
		do $$$AssertEquals(rs.supplierType, $list(e, 2), rs.supplierId_" type")
		do $$$AssertEquals(rs.delivered, $list(e, 3), rs.supplierId_" delivered")
		do $$$AssertEquals(+rs.pctLateVsPromised, $list(e, 4), rs.supplierId_" % late vs promised")
		do $$$AssertEquals(+rs.pctLateVsRequested, $list(e, 5), rs.supplierId_" % late vs requested")
	}
	do $$$AssertEquals(n, 6, "Suppliers")
}

/// The user bi reads the three views and nothing else: no SELECT on the base tables, read-only access to the SC
/// database, no access to the Monday Brief REST API.
Method TestReadOnlyUser()
{
	for view = "LateInbound", "CallFirst", "SupplierScorecard" {
		do $$$AssertEquals($SYSTEM.SQL.Security.CheckPrivilege("bi", 3, "MondayBrief_BI."_view, "s", "SC"), 1, "SELECT on "_view)
	}
	for table = "SC_Data.SupplyShipment", "SC_Data.Supplier", "SC_Data.RiskItem", "SC_Data.SalesOrder" {
		do $$$AssertEquals($SYSTEM.SQL.Security.CheckPrivilege("bi", 1, table, "s", "SC"), 0, "No SELECT on "_table)
	}
	do $$$AssertEquals($SYSTEM.Security.CheckUserPermission("bi", "%DB_SC", "W"), 0, "No write on the SC database")
	do $$$AssertEquals($SYSTEM.Security.CheckUserPermission("bi", "MondayBrief_API", "U"), 0, "No Monday Brief API")
	do $$$AssertEquals($SYSTEM.Security.CheckUserPermission("SuperUser", "MondayBrief_API", "U"), 1, "SuperUser keeps the API")
	new $namespace
	set $namespace = "%SYS"
	do ##class(Security.Users).Get("bi", .props)
	do $$$AssertEquals(props("Roles"), "MondayBriefBI", "Only the BI role")
	do ##class(Security.Roles).Get("MondayBriefBI", .role)
	do $$$AssertEquals(role("Resources"), "%DB_SC:R", "Read on the SC database only")
}

/// Distinct late trucks matching a condition.
ClassMethod Trucks(pWhere As %String) As %Integer [ Private ]
{
	quit ..Value("SELECT COUNT(DISTINCT shipmentId) FROM MondayBrief_BI.LateInbound WHERE "_pWhere)
}

ClassMethod Value(pSql As %String) [ Private ]
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, pSql)
	quit:rs.%SQLCODE<0 "SQLCODE "_rs.%SQLCODE_" "_rs.%Message
	quit:'rs.%Next() ""
	quit rs.%GetData(1)
}

}
