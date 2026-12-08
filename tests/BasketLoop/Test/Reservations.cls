/// Reservations and the lot-at-risk decision on the CrunchCo data at the default business clock (Monday 14 Dec 2026
/// 07:30). Expected numbers: scripts/reference_lot_at_risk.py and scripts/reference_allocation.py.
/// Every test runs in a transaction that is rolled back, so the data stays as installed.
Class BasketLoop.Test.Reservations Extends BasketLoop.Test.Case
{

/// The PART004 lot of 93 units that leaves the 21-day window at 16:46 on Monday.
Parameter LOT = "7c6c1fec-05e8-4c04-864c-c1be8d6d942e";

Method OnBeforeOneTest(testname As %String) As %Status
{
	tstart
	quit ##class(BasketLoop.Clock).Set(##class(BasketLoop.Clock).#DEFAULT)
}

Method OnAfterOneTest(testname As %String) As %Status
{
	trollback
	quit ##class(BasketLoop.Clock).Set(##class(BasketLoop.Clock).#DEFAULT)
}

/// OpenByUid: "" for a uid that does not exist, an exception for an SQL error (here a table that does not exist;
/// on 7/12 it was a user without the SELECT privilege, and the API answered 404 "Unknown item").
Method TestOpenByUidSqlError()
{
	do $$$AssertEquals(##class(BasketLoop.Reservations).OpenByUid("SC.Data.Product", "NOPE"), "", "Unknown uid: no object")
	set thrown = ""
	try { do ##class(BasketLoop.Reservations).OpenByUid("SC.Data.NoSuchTable", "x") } catch ex { set thrown = ex.DisplayString() }
	do $$$AssertTrue(thrown [ "SQLCODE", "SQL error thrown: "_thrown)
}

/// One lot is at risk before tomorrow's pick: the PART004 lot, 93 units, pick by 16:46, $418.50.
Method TestLotsAtRisk()
{
	do $$$AssertStatusOK(##class(BasketLoop.Risk.Engine).LotsAtRisk(##class(BasketLoop.Clock).Now(), .found), "LotsAtRisk runs")
	set n = 0, uid = "" for { set uid = $order(found(uid)) quit:uid=""  set n = n + 1 }
	do $$$AssertEquals(n, 1, "Lots at risk")
	set risk = ##class(BasketLoop.Reservations).OpenByUid("SC.Data.RiskItem", "LOTRISK-"_..#LOT)
	do $$$AssertTrue($isobject(risk), "Risk of the 16:46 lot")
	quit:'$isobject(risk)
	do $$$AssertEquals(risk.quantity, 93, "Units at risk")
	do $$$AssertEquals(risk.deadline, "2026-12-14 16:46:00", "Pick by")
	do $$$AssertEquals(risk.riskValue, 418.5, "Value at risk")
}

Method TestPickTodayPreview()
{
	do $$$AssertStatusOK(##class(BasketLoop.Reservations).ReserveForLot(..#LOT, "", 1, .r), "Preview runs")
	do $$$AssertEquals(r.lines, 47, "Lines")
	do $$$AssertEquals(r.units, 93, "Units")
	do $$$AssertEquals(r.firstDue, "2026-12-05", "Oldest due date")
	do $$$AssertEquals(r.lastDue, "2026-12-14", "Newest due date")
}

/// Pick today for real: the lot is fully reserved, 47 lines reserved whole, the risk goes away, and the candy cane
/// allocation for the backlog due today does not change (PROD001 and PROD008 do not use candy canes).
Method TestPickToday()
{
	do $$$AssertStatusOK(##class(BasketLoop.Reservations).ReserveForLot(..#LOT, "TEST", 0, .r), "Pick today runs")
	do $$$AssertEquals(r.lines, 47, "Lines reserved")
	do $$$AssertEquals(##class(BasketLoop.Reservations).Free(..#LOT), 0, "Lot fully reserved")
	do $$$AssertEquals(..Count("SC_Data.SalesOrderLine WHERE status = 'Reserved'"), 47, "Lines marked Reserved")
	do $$$AssertEquals(..Count("SC_Data.Reservation WHERE decisionId = 'TEST' AND lotId = '"_..#LOT_"'"), 47, "One reservation of the lot per line")
	do $$$AssertTrue(..Count("SC_Data.Reservation WHERE decisionId = 'TEST'") >= 235, "Whole BOM reserved (5 components per basket)")
	do $$$AssertStatusOK(##class(BasketLoop.Risk.Engine).LotsAtRisk(##class(BasketLoop.Clock).Now(), .found), "LotsAtRisk runs")
	do $$$AssertNotTrue($data(found("LOTRISK-"_..#LOT)), "No risk left on the lot")
	do $$$AssertStatusOK(##class(BasketLoop.SAM.Allocation).Plan("oldest", "2026-12-14", ##class(BasketLoop.SAM.LiveTables).%New(), .served, .avail), "Allocation plan runs")
	set n = 0, k = "" for { set k = $order(served(k)) quit:k=""  set n = n + 1 }
	do $$$AssertEquals(n, 39, "Candy cane allocation, oldest first, backlog due today")
}

/// After 16:46 the lot cannot ship: its Reserved lines are released whole and reopened.
Method TestReleaseAfterDeadline()
{
	do $$$AssertStatusOK(##class(BasketLoop.Reservations).ReserveForLot(..#LOT, "TEST", 0, .r), "Pick today runs")
	do $$$AssertStatusOK(##class(BasketLoop.Clock).Set("2026-12-14 17:00:00"), "Clock to 17:00")
	do $$$AssertStatusOK(##class(BasketLoop.Reservations).ReleaseInvalid(.released), "Release runs")
	do $$$AssertEquals(released, 47, "Lines released")
	do $$$AssertEquals(..Count("SC_Data.SalesOrderLine WHERE status = 'Reserved'"), 0, "No line left reserved")
	do $$$AssertEquals(..Count("SC_Data.Reservation WHERE decisionId = 'TEST' AND status = 'Reserved'"), 0, "No reservation left active")
}

/// No half baskets: with every candy cane taken, a gingerbread house basket (needs one) cannot be reserved, and
/// nothing is written.
Method TestNoHalfBasket()
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "UPDATE SC_Data.ProductInventory SET quantityReserved = quantity WHERE productId = 'PART001'")
	set before = ..Count("SC_Data.Reservation")
	set line = ..FirstOpenLine("PROD004")
	do $$$AssertTrue(line '= "", "An open PROD004 line exists")
	set sc = ##class(BasketLoop.Reservations).ReserveLine(line, "Allocation", "TEST", .prefer)
	do $$$AssertStatusNotOK(sc, "Reservation refused")
	do $$$AssertEquals(..Count("SC_Data.Reservation"), before, "Nothing written")
}

/// Two decisions never take the same units: after pick today, the allocation sees only the free stock.
Method TestNoDoubleCount()
{
	do $$$AssertStatusOK(##class(BasketLoop.Reservations).ReserveForLot(..#LOT, "TEST", 0, .r), "Pick today runs")
	do $$$AssertStatusOK(##class(BasketLoop.SAM.Allocation).Demand("2026-12-24", ##class(BasketLoop.SAM.LiveTables).%New(), .lines, .avail), "Demand runs")
	do $$$AssertEquals($get(avail("PART004")), 140, "Free shippable gingerbread after the lot is reserved")
}

/// Sequence 1: Sam approves the lot first, then the candy cane allocation (most baskets, backlog due today).
/// The allocation reserves 43 lines and takes its gingerbread from other lots; the lot stays at 93 reserved.
Method TestLotThenAllocation()
{
	do $$$AssertStatusOK(##class(BasketLoop.Reservations).ReserveForLot(..#LOT, "TEST-LOT", 0, .r), "Pick today runs")
	do $$$AssertStatusOK(##class(BasketLoop.SAM.Allocation).Apply("MostBaskets", "2026-12-14", "TEST-SAM", .a), "Allocation applied")
	do $$$AssertEquals(a.lines, 43, "Allocation lines reserved")
	do $$$AssertEquals(a.failed, 0, "Allocation lines refused")
	do ..CheckLotConsistent(93)
}

/// Sequence 2: allocation first, then the lot. The allocation's gingerbread house baskets take the first-expiring
/// gingerbread (the 16:46 lot) first, so pick today has fewer units left, and nothing is reserved twice.
Method TestAllocationThenLot()
{
	do $$$AssertStatusOK(##class(BasketLoop.SAM.Allocation).Apply("MostBaskets", "2026-12-14", "TEST-SAM", .a), "Allocation applied")
	do $$$AssertEquals(a.lines, 43, "Allocation lines reserved")
	set freeBefore = ##class(BasketLoop.Reservations).Free(..#LOT)
	do $$$AssertTrue(freeBefore < 93, "The allocation already used part of the lot (first expiring first)")
	do $$$AssertStatusOK(##class(BasketLoop.Reservations).ReserveForLot(..#LOT, "TEST-LOT", 0, .r), "Pick today runs")
	do $$$AssertEquals(r.units, freeBefore, "Pick today uses what was left")
	do ..CheckLotConsistent(93)
}

/// The lot's quantityReserved equals the sum of its active reservations and never exceeds its quantity.
Method CheckLotConsistent(pExpected As %Integer) [ Private ]
{
	set lot = ##class(BasketLoop.Reservations).OpenByUid("SC.Data.ProductInventory", ..#LOT)
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT SUM(quantity) AS n FROM SC_Data.Reservation WHERE lotId = ? AND status = 'Reserved'", ..#LOT)
	do rs.%Next()
	do $$$AssertEquals(lot.quantityReserved, +rs.n, "quantityReserved = sum of reservations")
	do $$$AssertEquals(lot.quantityReserved, pExpected, "Lot reserved units")
	do $$$AssertTrue(lot.quantityReserved <= lot.quantity, "Never more than the lot holds")
}

ClassMethod FirstOpenLine(pBasket As %String) As %String [ Private ]
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT TOP 1 l.uid FROM SC_Data.SalesOrderLine l JOIN SC_Data.SalesOrder o ON o.uid = l.salesOrderId WHERE o.orderStatus = 'Open' AND l.productId = ? AND l.status <> 'Reserved' ORDER BY o.requestedShipDate", pBasket)
	quit $select(rs.%Next():rs.uid, 1:"")
}

ClassMethod Count(pFrom As %String) As %Integer [ Private ]
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM "_pFrom)
	quit:rs.%SQLCODE<0 -1
	do rs.%Next()
	quit rs.n
}

}
