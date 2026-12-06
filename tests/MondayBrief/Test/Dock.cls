/// Shortage of today, dock check-in and the two flows of Sam's decisions, on the CrunchCo data at the default business
/// clock (Monday 14 Dec 2026 07:30). Expected numbers: scripts/reference_dock.py and scripts/reference_allocation.py.
/// Every test runs in a transaction that is rolled back, so the data stays as installed.
Class MondayBrief.Test.Dock Extends MondayBrief.Test.Case
{

/// Nearest overdue truck with candy canes (PART001): SUP-0003, 440 candy canes, 370 PART002, 60 PART015, ETA 8 Dec.
Parameter TRUCK = "d9882c88-e199-4d8b-a7c6-42243814230c";

Parameter TODAY = "2026-12-14";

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

/// Typical delay (80th percentile, nearest rank, of actual - estimated arrival): 2 days for each of the 6 suppliers.
Method TestTypicalDelay()
{
	do $$$AssertStatusOK(##class(MondayBrief.Inbound).TypicalDelay(.delay), "TypicalDelay runs")
	set n = 0, sup = ""
	for { set sup = $order(delay(sup), 1, d) quit:sup=""  set n = n + 1  do $$$AssertEquals(d, 172800, "Typical delay of "_sup) }
	do $$$AssertEquals(n, 6, "Suppliers")
}

/// 9 overdue trucks carry 2,198 candy canes; all are expected on 16 Dec 07:30; the nearest by the tie-break is d9882c88.
Method TestOverdueTrucks()
{
	do $$$AssertStatusOK(##class(MondayBrief.Inbound).OverdueTrucks("PART001", .trucks, .units), "OverdueTrucks runs")
	do $$$AssertEquals($order(trucks(""), -1), 9, "Overdue trucks with candy canes")
	do $$$AssertEquals(units, 2198, "Candy canes on them")
	do $$$AssertEquals($list(trucks(1), 1), ..#TRUCK, "Nearest truck")
	do $$$AssertEquals($list(trucks(1), 2), "SUP-0003", "Its supplier")
	do $$$AssertEquals($list(trucks(1), 4), "2026-12-16 07:30:00", "Expected arrival")
	do $$$AssertEquals($list(trucks(1), 5), 440, "Candy canes on it")
	do $$$AssertEquals($list(trucks(9), 4), "2026-12-16 07:30:00", "Last one expected at the same time")
}

/// Monday 7:30: candy canes are 63 short for the backlog due today; the shortage and the dock check-in are open.
Method TestRisksAtMonday()
{
	do $$$AssertStatusOK(##class(MondayBrief.Risk.Engine).ComputeRisks(##class(MondayBrief.Clock).Now()), "Risks computed")
	set shortage = ..Risk("SHORTAGE-PART001"), dock = ..Risk("DOCK-PART001")
	do $$$AssertEquals(shortage.status, "Open", "Shortage needs a decision")
	do $$$AssertEquals(shortage.quantity, 63, "Candy canes short")
	do $$$AssertEquals(..Count("SC_Data.RiskItem WHERE riskType = 'ComponentShortage' AND status <> 'Resolved'"), 1, "Only candy canes are short")
	do $$$AssertEquals(dock.status, "Open", "Dock check-in open")
	do $$$AssertEquals(dock.subjectId, ..#TRUCK, "Truck to check")
	do $$$AssertEquals(dock.deadline, "2026-12-16 07:30:00", "Expected arrival")
}

/// Flow (a): Sam confirms the truck before deciding. Three lots, expiring on the latest date in stock of each
/// component; 510 candy canes cover the 133 due today; both risks are resolved.
Method TestConfirmBeforeDecision()
{
	do $$$AssertStatusOK(##class(MondayBrief.Risk.Engine).ComputeRisks(##class(MondayBrief.Clock).Now()), "Risks computed")
	do $$$AssertStatusOK(##class(MondayBrief.Inbound).ConfirmArrival(..#TRUCK, "TEST", .result), "Truck confirmed")
	do $$$AssertEquals(result.lots.%Size(), 3, "Lots created")
	set lot = ##class(MondayBrief.Reservations).OpenByUid("SC.Data.ProductInventory", ..LotOf("PART001"))
	do $$$AssertTrue($isobject(lot), "Candy cane lot")
	quit:'$isobject(lot)
	do $$$AssertEquals(lot.quantity, 440, "Candy canes received")
	do $$$AssertEquals(lot.expirationDate, "2028-12-05 11:13:00", "Latest candy cane expiration in stock")
	set lot = ##class(MondayBrief.Reservations).OpenByUid("SC.Data.ProductInventory", ..LotOf("PART002"))
	do $$$AssertEquals(lot.expirationDate, "2027-01-27 09:56:00", "Latest PART002 expiration in stock")
	set ship = ##class(MondayBrief.Reservations).OpenByUid("SC.Data.SupplyShipment", ..#TRUCK)
	do $$$AssertEquals(ship.status, "Delivered", "Shipment delivered")
	do $$$AssertEquals(ship.actualTimeOfArrival, "2026-12-14 07:30:00", "Arrived at the business clock")
	set tl = $tlevel
	do $$$AssertStatusNotOK(##class(MondayBrief.Inbound).ConfirmArrival(..#TRUCK, "TEST", .again), "Second confirmation refused")
	// Bug seen on 28/11: the refusal rolled back the caller's transaction, and the first confirmation with it.
	do $$$AssertEquals($tlevel, tl, "Caller's transaction kept")
	do $$$AssertEquals(##class(MondayBrief.Reservations).OpenByUid("SC.Data.SupplyShipment", ..#TRUCK).status, "Delivered", "First confirmation kept")
	do $$$AssertStatusOK(##class(MondayBrief.Risk.Engine).ComputeRisks(##class(MondayBrief.Clock).Now()), "Risks recomputed")
	do $$$AssertEquals(..Risk("SHORTAGE-PART001").status, "Resolved", "No shortage left")
	do $$$AssertEquals(..Risk("DOCK-PART001").status, "Resolved", "No truck to check")
	do $$$AssertStatusOK(##class(MondayBrief.SAM.Allocation).Demand(..#TODAY, ##class(MondayBrief.SAM.LiveTables).%New(), .lines, .avail, .use, .margin, .need), "Demand runs")
	do $$$AssertNotTrue($data(avail("PART001")), "Candy canes no longer scarce")
}

/// Flow (b), option B: 43 lines reserved, 69 candy canes; 1 free and 64 still needed, the smallest line left needs 2:
/// nothing left to decide, so the shortage waits for supply (no second issue); the dock check-in stays open.
Method TestMostBasketsThenNoNewDecision()
{
	do $$$AssertStatusOK(##class(MondayBrief.Risk.Engine).ComputeRisks(##class(MondayBrief.Clock).Now()), "Risks computed")
	do $$$AssertStatusOK(##class(MondayBrief.SAM.Allocation).Apply("MostBaskets", ..#TODAY, "TEST-SAM", .a), "Option B applied")
	do $$$AssertEquals(a.lines, 43, "Lines reserved")
	do $$$AssertEquals(..FreeOf("PART001"), 1, "Candy canes left free")
	do $$$AssertStatusOK(##class(MondayBrief.Risk.Engine).ComputeRisks(##class(MondayBrief.Clock).Now()), "Risks recomputed")
	set shortage = ..Risk("SHORTAGE-PART001")
	do $$$AssertEquals(shortage.status, "AwaitingSupply", "No decision left")
	do $$$AssertEquals(shortage.quantity, 63, "Still short")
	do $$$AssertEquals(..Risk("DOCK-PART001").status, "Open", "Trucks still to check")
}

/// Flow (b), option C: 39 lines reserved (all 70 candy canes) and the supplier reminded: the shortage waits for supply
/// and the dock check-in is Reminded until the next business day.
Method TestOptionC()
{
	do $$$AssertStatusOK(##class(MondayBrief.Risk.Engine).ComputeRisks(##class(MondayBrief.Clock).Now()), "Risks computed")
	do $$$AssertStatusOK(##class(MondayBrief.SAM.Allocation).Apply("OldestFirstRemind", ..#TODAY, "TEST-SAM", .a), "Option C applied")
	do $$$AssertEquals(a.lines, 39, "Lines reserved")
	do $$$AssertEquals(a.scarce.%Get(0), "PART001", "Scarce component")
	set msg = ##class(MondayBrief.Inbound).ReminderFor("PART001", "TEST-SAM")
	do $$$AssertEquals(msg.shipmentId, ..#TRUCK, "Reminder about the nearest truck")
	do $$$AssertEquals(msg.supplierId, "SUP-0003", "To its supplier")
	do $$$AssertEquals(msg.units, 440, "Candy canes on it")
	do $$$AssertStatusOK(##class(MondayBrief.Inbound).MarkReminded("PART001"), "Reminder recorded")
	do $$$AssertNotTrue(##class(MondayBrief.Risk.Engine).IsActionable("DOCK-PART001", "NO-ISSUE"), "Dock decision no longer applicable")
	do $$$AssertStatusOK(##class(MondayBrief.Risk.Engine).ComputeRisks(##class(MondayBrief.Clock).Now()), "Risks recomputed")
	do $$$AssertEquals(..FreeOf("PART001"), 0, "No candy cane left free")
	do $$$AssertEquals(..Risk("SHORTAGE-PART001").status, "AwaitingSupply", "No decision left")
	do $$$AssertEquals(..Risk("DOCK-PART001").status, "Reminded", "Reminded today")
	do $$$AssertStatusOK(##class(MondayBrief.Clock).Set("2026-12-15 07:30:00"), "Clock to Tuesday")
	do $$$AssertStatusOK(##class(MondayBrief.Risk.Engine).ComputeRisks(##class(MondayBrief.Clock).Now()), "Risks recomputed on Tuesday")
	do $$$AssertNotEquals(..Risk("DOCK-PART001").status, "Reminded", "The reminder holds for one business day")
}

/// After option B, confirming the truck covers the 64 candy canes still needed: the shortage is resolved.
Method TestConfirmAfterDecision()
{
	do $$$AssertStatusOK(##class(MondayBrief.SAM.Allocation).Apply("MostBaskets", ..#TODAY, "TEST-SAM", .a), "Option B applied")
	do $$$AssertStatusOK(##class(MondayBrief.Inbound).ConfirmArrival(..#TRUCK, "TEST", .result), "Truck confirmed")
	do $$$AssertStatusOK(##class(MondayBrief.Risk.Engine).ComputeRisks(##class(MondayBrief.Clock).Now()), "Risks computed")
	do $$$AssertNotEquals(..Risk("SHORTAGE-PART001").status, "Open", "No shortage decision")
	do $$$AssertNotEquals(..Risk("SHORTAGE-PART001").status, "AwaitingSupply", "No shortage left")
	do $$$AssertEquals(..FreeOf("PART001"), 441, "Free candy canes")
}

/// SCO never raises a second issue for a record whose issue is closed (sco-bug-reports #9). Monday: the truck's issue
/// closes after the reminder. Tuesday the risk opens again: it must come back as a new record, DOCK-PART001~2.
Method TestNewEpisodeAfterClosedIssue()
{
	do $$$AssertStatusOK(##class(MondayBrief.Risk.Engine).ComputeRisks(##class(MondayBrief.Clock).Now()), "Monday risks")
	set issue = ##class(SC.Data.Issue).%New()
	set issue.uid = "TEST-ISSUE-DOCK", issue.description = "test", issue.triggerType = "KPI", issue.triggerObjectId = "DockCheckInToday"
	set issue.impactedObjectType = "RiskItem", issue.impactedObjectId = "DOCK-PART001", issue.status = "closed", issue.severity = 1
	do $$$AssertStatusOK(issue.%Save(), "Closed issue of the truck risk")
	do $$$AssertStatusOK(##class(MondayBrief.Inbound).MarkReminded("PART001"), "Reminder recorded")
	do $$$AssertStatusOK(##class(MondayBrief.Risk.Engine).ComputeRisks(##class(MondayBrief.Clock).Now()), "Monday risks again")
	do $$$AssertEquals(..Risk("DOCK-PART001").status, "Reminded", "Same record while the reminder holds")
	do $$$AssertNotTrue($isobject(##class(MondayBrief.Reservations).OpenByUid("SC.Data.RiskItem", "DOCK-PART001~2")), "No new episode on Monday")
	do $$$AssertStatusOK(##class(MondayBrief.Clock).Set("2026-12-15 07:30:00"), "Clock to Tuesday")
	do $$$AssertStatusOK(##class(MondayBrief.Risk.Engine).ComputeRisks(##class(MondayBrief.Clock).Now()), "Tuesday risks")
	do $$$AssertEquals(..Risk("DOCK-PART001~2").status, "Open", "Tuesday: a new episode, open")
	do $$$AssertEquals(..Risk("DOCK-PART001").status, "Resolved", "The old episode is resolved")
	set current = ##class(MondayBrief.Risk.Engine).Current("DOCK-PART001", .n)
	do $$$AssertEquals(n, 2, "Current episode")
	do $$$AssertEquals(current.uid, "DOCK-PART001~2", "Current record")
}

/// Without a closed issue a risk that opens again keeps its record (no needless new episodes).
Method TestSameEpisodeWithoutClosedIssue()
{
	do $$$AssertStatusOK(##class(MondayBrief.Risk.Engine).ComputeRisks(##class(MondayBrief.Clock).Now()), "Monday risks")
	do $$$AssertStatusOK(##class(MondayBrief.Inbound).MarkReminded("PART001"), "Reminder recorded")
	do $$$AssertStatusOK(##class(MondayBrief.Clock).Set("2026-12-15 07:30:00"), "Clock to Tuesday")
	do $$$AssertStatusOK(##class(MondayBrief.Risk.Engine).ComputeRisks(##class(MondayBrief.Clock).Now()), "Tuesday risks")
	do $$$AssertEquals(..Risk("DOCK-PART001").status, "Open", "Same record, open again")
	do $$$AssertNotTrue($isobject(##class(MondayBrief.Reservations).OpenByUid("SC.Data.RiskItem", "DOCK-PART001~2")), "No new episode")
}

/// Seen on 5/12 at container start: SCO closed the shortage issue as noLongerValid while the risk stayed Open (a KPI
/// update read the risk cube during a rebuild). The risk service sees it, and the next computation opens a new episode,
/// so the issue comes back.
Method TestNewEpisodeAfterWrongClose()
{
	do $$$AssertStatusOK(##class(MondayBrief.Risk.Engine).ComputeRisks(##class(MondayBrief.Clock).Now()), "Monday risks")
	set key = ##class(MondayBrief.Risk.Engine).ShortageUid("PART001"), before = ##class(MondayBrief.Risk.Engine).Current(key, .n)
	do $$$AssertEquals(before.status, "Open", "Shortage open")
	do $$$AssertStatusOK(..ClosedIssue(before.uid, "noLongerValid"), "Its issue closed as noLongerValid")
	do ##class(MondayBrief.Risk.Engine).WronglyClosed(.uids)
	do $$$AssertTrue($data(uids(before.uid)), "Seen by the risk service")
	do $$$AssertStatusOK(##class(MondayBrief.Risk.Engine).ComputeRisks(##class(MondayBrief.Clock).Now()), "Risks again")
	set after = ##class(MondayBrief.Risk.Engine).Current(key, .m)
	do $$$AssertEquals(m, n + 1, "A new episode")
	do $$$AssertEquals(after.status, "Open", "Open")
	do $$$AssertEquals(..Risk(before.uid).status, "Resolved", "The old episode is resolved")
	do ##class(MondayBrief.Risk.Engine).WronglyClosed(.uids)
	do $$$AssertNotTrue($data(uids(before.uid)), "Nothing left to repair")
}

/// Sam's decision closes the issue as bpl: a risk that stays Open after it keeps its episode (no repeated issue).
Method TestSameEpisodeAfterDecision()
{
	do $$$AssertStatusOK(##class(MondayBrief.Risk.Engine).ComputeRisks(##class(MondayBrief.Clock).Now()), "Monday risks")
	set key = ##class(MondayBrief.Risk.Engine).ShortageUid("PART001"), before = ##class(MondayBrief.Risk.Engine).Current(key, .n)
	do $$$AssertStatusOK(..ClosedIssue(before.uid, "bpl"), "Its issue closed by Sam's decision")
	do ##class(MondayBrief.Risk.Engine).WronglyClosed(.uids)
	do $$$AssertNotTrue($data(uids(before.uid)), "Not a wrong close")
	do $$$AssertStatusOK(##class(MondayBrief.Risk.Engine).ComputeRisks(##class(MondayBrief.Clock).Now()), "Risks again")
	set after = ##class(MondayBrief.Risk.Engine).Current(key, .m)
	do $$$AssertEquals(m, n, "Same episode")
	do $$$AssertEquals(after.status, "Open", "Still open")
}

/// A closed SCO issue of a KPI on a risk record.
ClassMethod ClosedIssue(pRiskUid As %String, pResolution As %String) As %Status [ Private ]
{
	set issue = ##class(SC.Data.Issue).%New()
	set issue.uid = "TEST-ISSUE-"_pResolution, issue.description = "test", issue.triggerType = "KPI", issue.triggerObjectId = "ShortageToday"
	set issue.impactedObjectType = "RiskItem", issue.impactedObjectId = pRiskUid, issue.status = "closed", issue.severity = 1
	set issue.resolutionType = pResolution
	quit issue.%Save()
}

Method Risk(pUid As %String) As SC.Data.RiskItem [ Private ]
{
	set risk = ##class(MondayBrief.Reservations).OpenByUid("SC.Data.RiskItem", pUid)
	quit:$isobject(risk) risk
	quit ##class(SC.Data.RiskItem).%New()
}

/// Uid of the lot the truck created for a component.
ClassMethod LotOf(pComponent As %String) As %String [ Private ]
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid FROM SC_Data.ProductInventory WHERE lotNumber = ? AND productId = ?", ..#TRUCK, pComponent)
	quit $select(rs.%Next():rs.uid, 1:"")
}

/// Free shippable units of a component (quantity - reserved, lots with at least 21 days, not in clearance).
ClassMethod FreeOf(pComponent As %String) As %Numeric [ Private ]
{
	set total = 0, rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid FROM SC_Data.ProductInventory WHERE productId = ? AND quantity > 0", pComponent)
	while rs.%Next() { set:##class(MondayBrief.Reservations).IsShippable(rs.uid) total = total + ##class(MondayBrief.Reservations).Free(rs.uid) }
	quit total
}

ClassMethod Count(pFrom As %String) As %Integer [ Private ]
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM "_pFrom)
	quit:rs.%SQLCODE<0 -1
	do rs.%Next()
	quit rs.n
}

}
