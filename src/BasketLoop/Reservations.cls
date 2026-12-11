/// Reservations: units of an inventory lot set aside for a sales order line by one of Sam's decisions.
/// One service for every decision, so two decisions never reserve the same units:
/// - a lot's free quantity is quantity - quantityReserved, and quantityReserved is the sum of its active reservations;
/// - an order line is reserved whole (every BOM component, in one transaction) or not at all, so no half baskets;
/// - a reserved line gets SalesOrderLine.status = "Reserved", and every analysis skips it.
/// The source of truth is SC.Data.Reservation (custom object); the two standard fields mirror it so that SCO views
/// and Scenario Analysis snapshots see the reservations too.
/// - one reservation change at a time (lock ^BasketLoop.Reservations, taken before the checks): seen on 11/12, two
///   POST /reservations at the same moment on one line both passed the checks and reserved the basket twice.
Class BasketLoop.Reservations
{

/// Seconds a reservation change waits for another one to finish before it gives up with an error.
Parameter LOCKTIMEOUT = 30;

Parameter LINERESERVED = "Reserved";

Parameter LINEOPEN = "Active";

Parameter CLEARANCE = "Clearance";

/// Reserve every component of an order line. pPrefer(component) = lot to take that component from first.
/// Fails without writing anything if any component lacks free shippable units.
/// pPlan(n) = $lb(component, lot, units, pickBy).
ClassMethod ReserveLine(pLineId As %String, pDecisionType As %String, pDecisionId As %String, ByRef pPrefer, Output pPlan) As %Status
{
	kill pPlan
	quit:'..Lock() ..Busy()
	set sc = $$$OK, tl = $tlevel
	try {
		set line = ..OpenByUid("SC.Data.SalesOrderLine", pLineId)
		if '$isobject(line) { $$$ThrowStatus($$$ERROR($$$GeneralError, "No order line "_pLineId)) }
		// From disk, under the lock: %OpenId returns the copy this process already holds (the API opens the line
		// before calling), which can predate a reservation committed by another process meanwhile (seen on 11/12).
		$$$ThrowOnError(line.%Reload())
		if line.status = ..#LINERESERVED { $$$ThrowStatus($$$ERROR($$$GeneralError, "Line already reserved: "_pLineId)) }
		set residual = line.quantity - ..Shipped(pLineId)
		if residual <= 0 { $$$ThrowStatus($$$ERROR($$$GeneralError, "Nothing left to ship on "_pLineId)) }
		set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT itemId, quantity FROM SC_Data.BOM WHERE productId = ?", line.productId)
		set n = 0
		while rs.%Next() {
			set comp = rs.itemId, need = residual * rs.quantity
			for lot = $get(pPrefer(comp)), "" {
				quit:need<=0
				if lot '= "" {
					set lots(1) = $listbuild(lot)
				} else {
					kill lots
					do ..ShippableLots(comp, .lots)
				}
				set k = ""
				for {
					set k = $order(lots(k), 1, entry) quit:k=""  quit:need<=0
					set lotId = $list(entry, 1)
					continue:'..IsShippable(lotId)
					set free = ..Free(lotId) - $get(used(lotId))
					continue:free<=0
					set take = $select(need<free:need, 1:free)
					set used(lotId) = $get(used(lotId)) + take, need = need - take
					set pPlan($increment(n)) = $listbuild(comp, lotId, take, ..PickBy(lotId))
				}
			}
			if need > 0 { $$$ThrowStatus($$$ERROR($$$GeneralError, "Not enough free shippable "_comp_" for "_pLineId)) }
		}
		if n = 0 { $$$ThrowStatus($$$ERROR($$$GeneralError, "No BOM for "_line.productId)) }
		set now = ##class(BasketLoop.Clock).Now()
		tstart
		for i=1:1:n {
			set r = ##class(SC.Data.Reservation).%New()
			set r.uid = "RES-"_$system.Util.CreateGUID()
			set r.salesOrderLineId = pLineId, r.salesOrderId = line.salesOrderId, r.basketId = line.productId
			set r.componentId = $list(pPlan(i), 1), r.lotId = $list(pPlan(i), 2), r.quantity = $list(pPlan(i), 3)
			set r.pickBy = $list(pPlan(i), 4), r.reservedAt = now, r.status = "Reserved"
			set r.decisionType = pDecisionType, r.decisionId = pDecisionId
			$$$ThrowOnError(r.%Save())
		}
		set lotId = ""
		for { set lotId = $order(used(lotId)) quit:lotId=""  $$$ThrowOnError(..SyncLot(lotId)) }
		set line.status = ..#LINERESERVED
		$$$ThrowOnError(line.%Save())
		tcommit
	} catch ex {
		set sc = ex.AsStatus()
	}
	while $tlevel > tl { trollback 1 }
	do ..Unlock()
	quit sc
}

/// Use an at-risk lot today: reserve it on the oldest open lines whose basket can be assembled now, that is, whose
/// basket uses no component in shortage today (those are decided by the allocation). Stops when the lot is used up.
/// pDryRun=1 computes the result without writing. pResult = {lines, baskets, units, value, firstDue, lastDue}.
ClassMethod ReserveForLot(pLotId As %String, pDecisionId As %String, pDryRun As %Boolean = 0, Output pResult As %DynamicObject) As %Status
{
	set sc = $$$OK, pResult = {"lines": 0, "baskets": 0, "units": 0, "value": 0}
	try {
		set lot = ..OpenByUid("SC.Data.ProductInventory", pLotId)
		if '$isobject(lot) { $$$ThrowStatus($$$ERROR($$$GeneralError, "No lot "_pLotId)) }
		set comp = lot.productId, free = ..Free(pLotId)
		// Components in shortage for the backlog due by today: their allocation is a separate decision.
		$$$ThrowOnError(##class(BasketLoop.SAM.Allocation).Demand(..Today(), ##class(BasketLoop.SAM.LiveTables).%New(), .x, .scarce))
		set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT productId, itemId, quantity FROM SC_Data.BOM")
		while rs.%Next() { set bom(rs.productId, rs.itemId) = rs.quantity }
		do ..OpenLines(.lines)
		set key = "", prefer(comp) = pLotId
		for {
			set key = $order(lines(key), 1, l) quit:key=""  quit:free<=0
			set basket = $list(l, 2), residual = $list(l, 3)
			continue:'$data(bom(basket, comp))
			set blocked = 0, c = ""
			for { set c = $order(scarce(c)) quit:c=""  if $data(bom(basket, c)) { set blocked = 1 quit } }
			continue:blocked
			set units = residual * bom(basket, comp)
			continue:units>free
			if pDryRun {
				set ok = 1
			} else {
				set ok = ..ReserveLine($list(l, 1), "LotAtRisk", pDecisionId, .prefer)
			}
			continue:'ok
			set free = free - units
			set pResult.lines = pResult.lines + 1, pResult.baskets = pResult.baskets + residual, pResult.units = pResult.units + units
			set:pResult.firstDue="" pResult.firstDue = $piece($list(l, 4), " ", 1)
			set pResult.lastDue = $piece($list(l, 4), " ", 1)
		}
		set pResult.value = $fnumber(pResult.units * ##class(BasketLoop.Cube.Util).UnitCost(comp), "", 2)
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// Send a lot to clearance: it leaves the shippable stock and the risks.
ClassMethod Clearance(pLotId As %String) As %Status
{
	set lot = ..OpenByUid("SC.Data.ProductInventory", pLotId)
	quit:'$isobject(lot) $$$ERROR($$$GeneralError, "No lot "_pLotId)
	set lot.status = ..#CLEARANCE
	quit lot.%Save()
}

/// Release the reservations that can no longer ship: a line with any active reservation on a lot that is no longer
/// shippable (below 21 days at the business clock, or in clearance) is released whole, and goes back to open.
ClassMethod ReleaseInvalid(Output pReleased As %Integer) As %Status
{
	set sc = $$$OK, pReleased = 0
	try {
		set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT salesOrderLineId, lotId FROM SC_Data.Reservation WHERE status = 'Reserved'")
		while rs.%Next() { set:'..IsShippable(rs.lotId) bad(rs.salesOrderLineId) = "" }
		set lineId = ""
		for {
			set lineId = $order(bad(lineId)) quit:lineId=""
			$$$ThrowOnError(..ReleaseLine(lineId))
			set pReleased = pReleased + 1
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// Release every Reserved reservation of a line (Picked ones stay), resync the lots, reopen the line.
ClassMethod ReleaseLine(pLineId As %String) As %Status
{
	quit:'..Lock() ..Busy()
	set sc = $$$OK, tl = $tlevel
	try {
		tstart
		set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID, lotId FROM SC_Data.Reservation WHERE salesOrderLineId = ? AND status = 'Reserved'", pLineId)
		while rs.%Next() {
			set r = ##class(SC.Data.Reservation).%OpenId(rs.ID)
			set r.status = "Released"
			$$$ThrowOnError(r.%Save())
			set lots(rs.lotId) = ""
		}
		set lotId = ""
		for { set lotId = $order(lots(lotId)) quit:lotId=""  $$$ThrowOnError(..SyncLot(lotId)) }
		set line = ..OpenByUid("SC.Data.SalesOrderLine", pLineId)
		if $isobject(line) { $$$ThrowOnError(line.%Reload()) }
		if $isobject(line) && (line.status = ..#LINERESERVED) {
			set line.status = ..#LINEOPEN
			$$$ThrowOnError(line.%Save())
		}
		tcommit
	} catch ex {
		set sc = ex.AsStatus()
	}
	while $tlevel > tl { trollback 1 }
	do ..Unlock()
	quit sc
}

/// Take the reservation lock (1) or give up after LOCKTIMEOUT seconds (0).
/// Order with the risk refresh lock: a refresh may take this lock (ReleaseInvalid), so nothing that holds this lock
/// calls the refresh; the API and the call action refresh after the reservation returns.
ClassMethod Lock() As %Boolean [ Private ]
{
	lock +^BasketLoop.Reservations:..#LOCKTIMEOUT
	quit $test
}

/// Immediate unlock: a caller inside a transaction (the unit tests) must not hold the lock until it commits.
ClassMethod Unlock() [ Private ]
{
	lock -^BasketLoop.Reservations#"I"
}

ClassMethod Busy() As %Status [ Private ]
{
	quit $$$ERROR($$$GeneralError, "Reservations busy: another reservation change still running after "_..#LOCKTIMEOUT_" s")
}

/// quantityReserved of a lot = sum of its active (Reserved or Picked) reservations.
ClassMethod SyncLot(pLotId As %String) As %Status
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT SUM(quantity) AS n FROM SC_Data.Reservation WHERE lotId = ? AND status IN ('Reserved','Picked')", pLotId)
	do rs.%Next()
	set lot = ..OpenByUid("SC.Data.ProductInventory", pLotId)
	quit:'$isobject(lot) $$$ERROR($$$GeneralError, "No lot "_pLotId)
	// From disk: a copy held by the caller would save its old values of the other fields too.
	set sc = lot.%Reload()
	quit:'sc sc
	set lot.quantityReserved = +rs.n
	quit lot.%Save()
}

/// Free units of a lot: quantity - quantityReserved, read from disk (SQL), not from a copy the process may hold.
ClassMethod Free(pLotId As %String) As %Numeric
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT quantity, quantityReserved FROM SC_Data.ProductInventory WHERE uid = ?", pLotId)
	if rs.%SQLCODE < 0 { $$$ThrowStatus($$$ERROR($$$SQLCode, rs.%SQLCODE, rs.%Message)) }
	quit:'rs.%Next() 0
	quit rs.quantity - (+rs.quantityReserved)
}

/// A lot can be shipped: at least 21 days of shelf life at the business clock and not in clearance.
ClassMethod IsShippable(pLotId As %String) As %Boolean
{
	set lot = ..OpenByUid("SC.Data.ProductInventory", pLotId)
	quit:'$isobject(lot) 0
	quit:lot.status=..#CLEARANCE 0
	quit ##class(BasketLoop.Cube.Util).ShelfStatus(lot.expirationDate, lot.quantity) = "Shippable"
}

/// Latest time a lot can leave the warehouse with 21 days of shelf life: expiration - 21 days.
ClassMethod PickBy(pLotId As %String) As %String
{
	set lot = ..OpenByUid("SC.Data.ProductInventory", pLotId)
	quit:'$isobject(lot)||(lot.expirationDate="") ""
	set h = $zdatetimeh(lot.expirationDate, 3)
	quit $zdatetime(($piece(h, ",") - ##class(BasketLoop.Cube.Util).#MINSHELFDAYS)_","_$piece(h, ",", 2), 3)
}

/// Shippable lots of a component, first expiring first: lots(n) = $lb(lotId).
ClassMethod ShippableLots(pComponent As %String, Output lots) [ Private ]
{
	kill lots
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, expirationDate FROM SC_Data.ProductInventory WHERE productId = ? AND quantity > 0", pComponent)
	while rs.%Next() {
		continue:'..IsShippable(rs.uid)
		set sorted(rs.expirationDate_"|"_rs.uid) = rs.uid
	}
	set k = "", n = 0
	for { set k = $order(sorted(k), 1, uid) quit:k=""  set lots($increment(n)) = $listbuild(uid) }
}

/// Open order lines not reserved yet, oldest first: lines(sortKey) = $lb(lineId, basket, residual, requestedShipDate).
/// Same perimeter and tie-break as the allocation, without the ship-by limit.
ClassMethod OpenLines(Output lines) [ Private ]
{
	kill lines
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT salesOrderLineId, quantityShipped FROM SC_Data.SalesShipmentLine")
	while rs.%Next() { set shipped(rs.salesOrderLineId) = $get(shipped(rs.salesOrderLineId)) + rs.quantityShipped }
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT l.uid, l.productId, l.quantity, l.lineNumber, l.status, o.uid AS orderId, o.requestedShipDate, o.orderPlacedDate "_
		"FROM SC_Data.SalesOrderLine l JOIN SC_Data.SalesOrder o ON o.uid = l.salesOrderId WHERE o.orderStatus IN ('Open','PartialShip')")
	while rs.%Next() {
		continue:rs.status=..#LINERESERVED
		set residual = rs.quantity - $get(shipped(rs.uid), 0)
		continue:residual<=0
		set lines(rs.requestedShipDate_"|"_rs.orderPlacedDate_"|"_rs.orderId_"|"_$justify(rs.lineNumber, 8)_"|"_rs.uid) = $listbuild(rs.uid, rs.productId, residual, rs.requestedShipDate)
	}
}

ClassMethod Shipped(pLineId As %String) As %Numeric [ Private ]
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT quantityShipped FROM SC_Data.SalesShipmentLine WHERE salesOrderLineId = ?", pLineId)
	set n = 0
	while rs.%Next() { set n = n + rs.quantityShipped }
	quit n
}

ClassMethod Today() As %String [ Private ]
{
	quit $piece(##class(BasketLoop.Clock).Now(), " ", 1)
}

/// Open a SCO data object by uid (every SC.Data class has a unique uid). "" if there is no such uid; an SQL error
/// (e.g. a user without the SELECT privilege, SQLCODE -99) throws instead of looking like "not found" (seen on 7/12:
/// GET /lots/next answered 404 "Unknown item" to a user without privileges).
ClassMethod OpenByUid(pClass As %String, pUid As %String) As %RegisteredObject
{
	set table = $translate($piece(pClass, ".", 1, *-1), ".", "_")_"."_$piece(pClass, ".", *)
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID FROM "_table_" WHERE uid = ?", pUid)
	if rs.%SQLCODE < 0 { $$$ThrowStatus($$$ERROR($$$SQLCode, rs.%SQLCODE, rs.%Message)) }
	quit:'rs.%Next() ""
	quit $classmethod(pClass, "%OpenId", rs.ID)
}

}
