/// Task 2: the in-stock lot of an item that expires next, skipping lots that cannot ship. Pure reads; the REST API
/// (MondayBrief.API) and the Brief use them. Same rules as the reservations (MondayBrief.Reservations):
/// - reference time = ship date at the time of day of the business clock (default: the business clock itself);
/// - a lot can ship if it has quantity, is not in clearance, has more than 21 days of shelf life at the reference time
///   and has free units (quantity - quantityReserved);
/// - lots in order of expiration date, then lot id; each lot before the answer is listed with the first reason that
///   applies: ZERO_QUANTITY, EXPIRED, UNDER_21_DAYS, CLEARANCE, FULLY_RESERVED.
/// Expected numbers: scripts/reference_next_lot.py.
Class MondayBrief.Lots
{

/// pResult = {item, itemName, referenceTime, minShelfLifeDays, lot: {...} or null, skippedLots: [...]}.
/// Errors: unknown item, ship date not YYYY-MM-DD or before the business date.
ClassMethod Next(pItem As %String, pShipDate As %String = "", Output pResult As %DynamicObject) As %Status
{
	set pResult = ""
	set sc = $$$OK
	try {
		set product = ##class(MondayBrief.Reservations).OpenByUid("SC.Data.Product", pItem)
		if '$isobject(product) { $$$ThrowStatus($$$ERROR($$$GeneralError, "Unknown item "_pItem)) }
		$$$ThrowOnError(..ReferenceTime(pShipDate, .ref))
		set pResult = {"item": (pItem), "itemName": (product.name), "referenceTime": (ref), "minShelfLifeDays": (##class(MondayBrief.Cube.Util).#MINSHELFDAYS), "lot": null, "skippedLots": []}
		set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, expirationDate, quantity, quantityReserved, status, siteLocationId FROM SC_Data.ProductInventory WHERE productId = ?", pItem)
		while rs.%Next() { set sorted(rs.expirationDate_"|"_rs.uid) = $listbuild(rs.uid, rs.expirationDate, +rs.quantity, +rs.quantityReserved, rs.status, rs.siteLocationId) }
		set key = ""
		for {
			set key = $order(sorted(key), 1, row) quit:key=""
			set reason = ..SkipReason($list(row, 2), $list(row, 3), $list(row, 4), $list(row, 5), ref)
			set lot = {"lotId": ($list(row, 1)), "expirationDate": ($list(row, 2)), "quantity": ($list(row, 3)), "reserved": ($list(row, 4)), "free": ($list(row, 3) - $list(row, 4))}
			if reason '= "" {
				set lot.reason = reason
				do pResult.skippedLots.%Push(lot)
				continue
			}
			set lot.siteLocationId = $list(row, 6)
			set lot.daysOfShelfLife = $fnumber((..Secs($list(row, 2)) - ..Secs(ref)) / 86400, "", 1)
			set lot.pickBy = ##class(MondayBrief.Reservations).PickBy($list(row, 1))
			set pResult.lot = lot
			quit
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// Why a lot cannot be the answer at the reference time, "" if it can.
ClassMethod SkipReason(pExpiration As %String, pQuantity As %Numeric, pReserved As %Numeric, pStatus As %String, pRef As %String) As %String
{
	quit:pQuantity<=0 "ZERO_QUANTITY"
	if pExpiration '= "" {
		set secs = ..Secs(pExpiration) - ..Secs(pRef)
		quit:secs<=0 "EXPIRED"
		quit:secs<=(##class(MondayBrief.Cube.Util).#MINSHELFDAYS * 86400) "UNDER_21_DAYS"
	}
	quit:pStatus=##class(MondayBrief.Reservations).#CLEARANCE "CLEARANCE"
	quit:(pQuantity - pReserved)<=0 "FULLY_RESERVED"
	quit ""
}

/// Reference time: pShipDate (YYYY-MM-DD, not before the business date) at the time of day of the business clock.
ClassMethod ReferenceTime(pShipDate As %String, Output pRef As %String) As %Status
{
	set now = ##class(MondayBrief.Clock).Now(), pRef = now
	quit:pShipDate="" $$$OK
	if pShipDate '? 4N1"-"2N1"-"2N { quit $$$ERROR($$$GeneralError, "shipDate must be YYYY-MM-DD: "_pShipDate) }
	set d = $zdateh(pShipDate, 3, , , , , , , "")
	if d = "" { quit $$$ERROR($$$GeneralError, "Invalid shipDate "_pShipDate) }
	if d < ##class(MondayBrief.Clock).Today() { quit $$$ERROR($$$GeneralError, "shipDate "_pShipDate_" is before the business date "_$piece(now, " ", 1)) }
	set pRef = pShipDate_" "_$piece(now, " ", 2)
	quit $$$OK
}

/// Today's pick list: the active reservations (status Reserved), lots leaving the 21-day window before the next pick
/// first, then by pick-by time, lot and order line. pResult = {referenceTime, count, lines: [...], lots: [...]}:
/// lots is the same list by lot, what the warehouse team picks from the shelf (units, order lines, baskets).
ClassMethod PickList(Output pResult As %DynamicObject) As %Status
{
	set sc = $$$OK
	try {
		set now = ##class(MondayBrief.Clock).Now(), next = ##class(MondayBrief.Inbound).Secs(now) + 86400
		set pResult = {"referenceTime": (now), "lines": []}
		set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, salesOrderLineId, salesOrderId, basketId, componentId, lotId, quantity, decisionType, decisionId, pickBy FROM SC_Data.Reservation WHERE status = 'Reserved'")
		while rs.%Next() {
			set urgent = (rs.pickBy '= "") && (..Secs(rs.pickBy) <= next)
			set line = {"lotId": (rs.lotId), "componentId": (rs.componentId), "componentName": (##class(MondayBrief.Cube.Util).ProductName(rs.componentId)), "quantity": (+rs.quantity), "pickBy": (rs.pickBy), "salesOrderId": (rs.salesOrderId), "salesOrderLineId": (rs.salesOrderLineId), "basketId": (rs.basketId), "decisionType": (rs.decisionType), "decisionId": (rs.decisionId)}
			do line.%Set("lotAtRisk", urgent, "boolean")
			set sorted('urgent, rs.pickBy_"|"_rs.lotId_"|"_rs.salesOrderLineId_"|"_rs.uid) = line
		}
		set pResult.lots = []
		for u = 0, 1 {
			set key = ""
			for {
				set key = $order(sorted(u, key), 1, line) quit:key=""
				do pResult.lines.%Push(line)
				set lot = line.lotId
				if '$data(byLot(lot)) {
					set byLot(lot) = {"lotId": (lot), "componentId": (line.componentId), "componentName": (line.componentName), "pickBy": (line.pickBy), "units": 0, "orderLines": 0, "baskets": {}, "decisions": []}
					do byLot(lot).%Set("lotAtRisk", line.lotAtRisk, "boolean")
					set order($increment(order)) = lot
				}
				set entry = byLot(lot), entry.units = entry.units + line.quantity
				if '$data(seen(lot, line.salesOrderLineId)) { set seen(lot, line.salesOrderLineId) = "", entry.orderLines = entry.orderLines + 1  do entry.baskets.%Set(line.basketId, entry.baskets.%Get(line.basketId) + 1) }
				if '$data(kind(lot, line.decisionType)) { set kind(lot, line.decisionType) = ""  do entry.decisions.%Push(line.decisionType) }
			}
		}
		for i=1:1:$get(order) { do pResult.lots.%Push(byLot(order(i))) }
		set pResult.count = pResult.lines.%Size()
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

ClassMethod Secs(pTimestamp As %String) As %Integer [ Private ]
{
	quit ##class(MondayBrief.Inbound).Secs(pTimestamp)
}

}
